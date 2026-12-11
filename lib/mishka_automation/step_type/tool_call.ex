# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.ToolCall do
  @moduledoc """
  Calls one tool of the Library (#156, `MishkaAutomation.Tools`): an operation an installed
  extension declares on `agent:operations`, the Ash action of one of its resources, such as
  `blog:blog_post:publish`. Its `args` may hold `{{path}}` placeholders, filled from the run as a
  signal's data is (`%{"id" => "{{input.post.id}}"}`); an update or a removal names its record
  by `id`.

  It obeys the site's choices in the Library (`MishkaAutomation.Settings.StandIns`), read again
  each time it runs:

    * a tool turned off ("Turn it off") fails the step with "This tool is off.", never tried
      again;
    * "Never" fails it the same way;
    * "Ask first" opens a card for the person the run acts as (or the people `answered_by`
      names) and calls the tool only once it is approved; refused, the step ends `rejected`;
    * "Without asking" calls it at once.

  The call runs as the run's person on the run's site (`actor`, `tenant`), so the CMS's policies
  hold for it as for them, and carries the run's origin (`MishkaAutomation.Engine.Origin.opts/2`),
  so the CMS event it fires does not start its own workflow again. It says it may change the
  tool's resource (`writes_for/1`), which the Audit's `trigger_loop` reads. Its output is the
  record the action answered as plain fields (`MishkaAutomation.Triggers.Events.fields/1`), a
  read's records under `records`, and a `made` line.

  A read is bounded: it hands on at most `limit` records (50 unless set, at most 500), with how
  many there are in all under `count` and how many it left out under `more` (one count, only when
  there are more than `limit`). With `since` (a time, or `{{path}}` to one, such as a schedule's
  `{{input.since}}`) it reads only the records made since then (`inserted_at`); a tool whose
  records keep no such time fails the step with a sentence. An empty `since` reads them all.

  A repeat may call the tool twice (`repeat: :unsafe`): an Ash action has no key it honours, so a
  step of it is tried once.
  """

  use MishkaAutomation.StepType,
    key: "cms.tool_call",
    label: "Use a CMS tool",
    summary: "Calls a tool of the Library, as its policy on the site allows.",
    kind: :tool,
    effect: :undoable,
    repeat: :unsafe,
    waits: true,
    outcomes: ["ok", "rejected"],
    failures: ["rejected"],
    settings: MishkaAutomation.StepType.ToolCall.Settings

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.StepType.{Helpers, Human, Made}
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Triggers.Events

  defmodule Settings do
    @moduledoc "The tool it calls, by name, what it hands it, and who answers when it asks first."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :tool, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=160, regex=^[a-z0-9_]+(:[a-z0-9_]+)+$)"

      dynamic_field :args,
        doc: "Names and values the tool is handed; {{path}} takes a value of the run."

      field :answered_by, list(String.t()),
        derives: "validate(optional=[list])",
        doc: "Who answers its card when the tool asks first; empty: the person the run acts as."

      field :since, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200])",
        doc: "A read: only records made since this time; {{path}} takes it from the run."

      field :limit, integer(),
        default: 50,
        derives: "sanitize(string_integer) validate(optional=[integer, min_len=1, max_len=500])",
        doc: "A read: at most this many records are handed on; the rest are counted."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      tool: gettext("Tool"),
      args: gettext("What it hands the tool"),
      answered_by: gettext("Who answers when it asks first"),
      since: gettext("Only records made since (a read)"),
      limit: gettext("At most this many records (a read)")
    }

  @impl MishkaAutomation.StepType
  @doc "The tool's resource, as `<app>:<resource>`, unless the tool only reads."
  def writes_for(%{tool: name}) when is_binary(name) do
    case {Tools.of(name), String.split(name, ":")} do
      {%{risk: :read}, _parts} -> []
      {_tool, [app, resource | _action]} -> [app <> ":" <> resource]
      _other -> []
    end
  end

  def writes_for(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the tool and what it would be handed."
  def preview(settings, context),
    do: %{"tool" => settings.tool, "args" => Helpers.filled(settings.args, context[:data] || %{})}

  @impl MishkaAutomation.StepType
  @doc """
  An output like a real one, for the steps after it in a sandbox run: no records for a read
  (the sandbox writes every call down, a read too, since a tool's risk is not its effect).
  """
  def sample(%{tool: name}, _context) do
    case Tools.of(name) do
      %{risk: :read} -> %{"records" => [], "count" => 0, "more" => 0}
      _change -> %{}
    end
  end

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    tool = Tools.of(settings.tool)
    site_id = context[:site_id]

    with :ok <- declared(tool), :ok <- on(tool, site_id) do
      case {policy(tool, site_id), context[:resume]} do
        {:never, _resume} ->
          refused(gettext("This tool never runs from a workflow on this site."))

        {:ask, nil} ->
          {:ok, %{wait: %{decision: decision(tool, settings, data, context)}}}

        {:ask, %{"answer" => "approved"}} ->
          call(tool, settings, data, context)

        {:ask, resume} ->
          {:ok, %{outcome: "rejected", output: Map.take(resume, ["note", "by"])}}

        {:alone, _resume} ->
          call(tool, settings, data, context)
      end
    end
  end

  defp declared(%{missing?: true, name: name}),
    do: refused(gettext("No installed extension has the tool %{name}.", name: name))

  defp declared(_tool), do: :ok

  defp on(%{name: name}, site_id) do
    case MapSet.member?(StandIns.tools_off(site_id), name) do
      true -> refused(gettext("This tool is off."))
      false -> :ok
    end
  end

  @doc """
  What the tool may do alone on `site_id`: the site's choice in the Library, else All sites',
  else the tool's default (`MishkaAutomation.Tools`).
  """
  @spec policy(Tools.t(), String.t() | nil) :: :alone | :ask | :never
  def policy(tool, site_id), do: Map.get(StandIns.tool_policies(site_id), tool.name, tool.default)

  defp decision(tool, settings, data, context) do
    Human.decision(
      "approval",
      %{
        prompt: gettext("May this workflow use the tool %{name}?", name: tool.name),
        answered_by: answerers(settings.answered_by, context[:actor]),
        form: nil,
        timeout_hours: nil
      },
      data,
      context
    )
  end

  defp answerers([_one | _more] = names, _actor), do: names
  defp answerers(_none, %{id: id}), do: ["user:" <> id]
  defp answerers(_none, _nobody), do: []

  defp call(tool, settings, data, context) do
    args = Helpers.filled(settings.args, data)
    opts = Origin.opts(context, tenant: context[:site_id], actor: context[:actor])

    case Ash.Resource.Info.action(tool.resource, tool.action) do
      %{type: :read} -> tool |> read(args, opts, bounds(settings, data)) |> answered(tool)
      %{type: type} -> type |> called(tool, args, opts) |> answered(tool)
      nil -> refused(gettext("The tool %{name} has no action to call.", name: tool.name))
    end
  end

  defp bounds(settings, data),
    do: %{since: Helpers.written(settings.since, data), limit: settings.limit || 50}

  # A read hands on at most `limit` records; one more is read to tell whether there are more,
  # and only then are they counted.
  defp read(tool, args, opts, %{limit: limit} = bounds) do
    query = Ash.Query.for_read(tool.resource, tool.action, args, opts)

    with {:ok, query} <- since(query, tool.resource, bounds.since),
         {:ok, read} <- query |> Ash.Query.limit(limit + 1) |> Ash.read(opts) do
      read |> listed() |> counted(query, limit, opts)
    end
  end

  # A read action whose pagination is required answers a page.
  defp listed(%{results: records}) when is_list(records), do: records
  defp listed(records), do: records

  defp since(query, _resource, ""), do: {:ok, query}

  defp since(query, resource, text) do
    with {:ok, at, _offset} <- DateTime.from_iso8601(text),
         %{} <- Ash.Resource.Info.attribute(resource, :inserted_at) do
      {:ok, Ash.Query.filter(query, inserted_at >= ^at)}
    else
      nil ->
        {:error,
         gettext("This tool's records keep no time they were made, so Since cannot be used.")}

      {:error, _bad} ->
        {:error, gettext("Since is not a time: %{since}", since: text)}
    end
  end

  defp counted(records, _query, limit, _opts) when length(records) <= limit,
    do: {:ok, {:read, records, length(records)}}

  defp counted(records, query, limit, opts) do
    with {:ok, count} <- Ash.count(query, opts),
         do: {:ok, {:read, Enum.take(records, limit), count}}
  end

  defp called(:create, tool, args, opts),
    do: tool.resource |> Ash.Changeset.for_create(tool.action, args, opts) |> Ash.create(opts)

  defp called(:action, tool, args, opts),
    do:
      tool.resource
      |> Ash.ActionInput.for_action(tool.action, args, opts)
      |> Ash.run_action(opts)

  defp called(type, tool, args, opts) when type in [:update, :destroy] do
    {id, args} = Map.pop(args, "id")

    with {:ok, record} <- Ash.get(tool.resource, id, opts) do
      changed(type, record, tool.action, args, opts)
    end
  end

  defp changed(:update, record, action, args, opts),
    do: record |> Ash.Changeset.for_update(action, args, opts) |> Ash.update(opts)

  defp changed(:destroy, record, action, args, opts),
    do:
      record
      |> Ash.Changeset.for_destroy(action, args, opts)
      |> Ash.destroy(Keyword.put(opts, :return_destroyed?, true))

  defp answered({:ok, {:read, records, count}}, tool),
    do:
      ok(
        %{
          "records" => Enum.map(records, &Events.fields/1),
          "count" => count,
          "more" => count - length(records)
        },
        tool,
        nil
      )

  defp answered({:ok, records}, tool) when is_list(records),
    do: ok(%{"records" => Enum.map(records, &Events.fields/1)}, tool, nil)

  defp answered({:ok, %{id: id} = record}, tool), do: ok(Events.fields(record), tool, id)
  defp answered({:ok, value}, tool), do: ok(%{"result" => plain(value)}, tool, nil)
  defp answered(:ok, tool), do: ok(%{}, tool, nil)
  defp answered({:error, error}, _tool), do: refused(sentence(error))

  defp ok(output, tool, id) do
    made =
      Made.line(
        gettext("The tool %{name} ran", name: tool.name),
        id && gettext("record %{id}", id: id)
      )

    {:ok, %{outcome: "ok", output: Map.put(output, "made", [made])}}
  end

  defp plain(value) when is_map(value), do: Events.fields(value)
  defp plain(value), do: value

  defp sentence(message) when is_binary(message), do: message
  defp sentence(error) when is_exception(error), do: Exception.message(error)
  defp sentence(_error), do: gettext("The tool could not run.")

  defp refused(message), do: {:error, %{message: message, retryable: false}}
end
