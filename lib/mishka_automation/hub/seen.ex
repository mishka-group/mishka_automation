# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Seen do
  @moduledoc """
  A yes belongs to the record as the card showed it (ADR 0061). A call that changes or removes a
  record and asks a person first keeps, beside its sealed arguments, a mark of each field the record
  held when the card opened (`of/1`). Once approved, `MishkaAutomation.Hub.Call` compares them with
  the record as it is (`changed/2`) and runs nothing when one differs: the agent reads which, and
  asks again.

  The write itself (`run/4`) takes only the record that was compared: it carries the record's own
  update time as a condition of the change (`Ash.Changeset.filter/2`), so a change that lands
  between the look and the write is met in the write's own transaction and looked at again.

  A mark is `MishkaAutomation.Tools.Handed.seal/1`'s: it cannot be read back. Left out are the
  record's own update time and the fields that move while nobody edits the record, such as when a
  trigger last fired (`moving/1`). A record that works by itself all the time, a run or an index
  under way (`:all`), is held only to what the card said of it: its name and the fields the call
  writes. An extension names its own in the config:

      config :mishka_automation, :hub_moving, %{
        MyShop.Order => [:last_seen_at],
        MyShop.Import => :all
      }
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.Error
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Handed

  require Ash.Expr

  @tries 3
  @names [:name, :title, :label, :subject, :slug, :key, :path]
  @moving %{
    MishkaAutomation.Alert => [:told_at, :held, :held_at],
    MishkaAutomation.Budget => [:held_told_for, :near_told_for],
    MishkaAutomation.ChannelAccount => [:hints, :found, :failure, :shaken_at, :heard_at],
    MishkaAutomation.CodingMachine => [:last_seen_at, :version, :agents, :boxes],
    MishkaAutomation.Connection => [:last_used_at, :refused_at, :skipping_since, :tried_at],
    MishkaAutomation.EvalFullRun => :all,
    MishkaAutomation.EvalRun => :all,
    MishkaAutomation.EvalSuite => [:changes_since, :asked_at, :asked_why, :asked_for],
    MishkaAutomation.HubClient => [:last_used_at, :reminded_at, :app],
    MishkaAutomation.HubServer => [
      :health,
      :failures,
      :retry_at,
      :down_since,
      :checked_at,
      :last_ms,
      :last_error,
      :refused_at,
      :checks,
      :tools_read_at,
      :protocol_version,
      :spec_facts,
      :offered
    ],
    MishkaAutomation.HubSignIn => [:last_used_at],
    MishkaAutomation.KnowledgeCapture => :all,
    MishkaAutomation.KnowledgeItem => :all,
    MishkaAutomation.KnowledgeSource => [:next_run_at, :last_run_at, :last_run],
    MishkaAutomation.KnowledgeSpace => :all,
    MishkaAutomation.Model => [:conformance_at, :checks],
    MishkaAutomation.ModelProvider => [
      :conformance_at,
      :testing_at,
      :testing_models,
      :last_test,
      :cap_told_for
    ],
    MishkaAutomation.Run => :all,
    MishkaAutomation.Trigger => [
      :last_fired_at,
      :next_at,
      :deep_stops,
      :deep_stopped_on,
      :deep_stopped_at
    ],
    MishkaAutomation.Workflow => [
      :skipping_name,
      :skipping_count,
      :skipping_since,
      :skipping_connection_id,
      :unreadable_since,
      :unreadable_why,
      :turning_away_since,
      :too_old_told_on
    ]
  }

  @typedoc "A mark of each field of a record, by the field's name."
  @type t :: %{String.t() => String.t()}

  @doc """
  The marks of `record`'s fields, or nil for a call that changes no record. `writes` are the names of
  the inputs the call sends, all that is marked beside its name of a record that works by itself.
  """
  @spec of(struct() | nil, [String.t()]) :: t() | nil
  def of(record, writes \\ [])
  def of(nil, _writes), do: nil

  def of(%resource{} = record, writes) do
    for %{name: name} <- held(resource, writes),
        {:ok, value} <- [value(record, name)],
        into: %{},
        do: {to_string(name), mark(value)}
  end

  # A field may hold what JSON has no word for, a key's bytes or a tuple, so its term is marked.
  defp mark(value),
    do: value |> :erlang.term_to_binary([:deterministic]) |> Base.encode64() |> Handed.seal()

  defp held(resource, writes) do
    keys = Info.primary_key(resource)
    moving = moving(resource)

    for %{name: name, update_default: nil} = attribute <- Info.attributes(resource),
        name not in keys,
        said?(name, moving, writes),
        do: attribute
  end

  defp said?(name, :all, writes), do: name in @names or to_string(name) in writes
  defp said?(name, moving, _writes), do: name not in moving

  @doc "The fields of `resource` that move while nobody edits a record, or `:all`; see the moduledoc."
  @spec moving(module()) :: [atom()] | :all
  def moving(resource) do
    given = Application.get_env(:mishka_automation, :hub_moving, %{})

    case Map.get(given, resource, []) do
      :all -> :all
      more -> with own when is_list(own) <- Map.get(@moving, resource, []), do: own ++ more
    end
  end

  @doc "The resources whose moving fields are named here, for the test that finds each field."
  @spec moving() :: %{module() => [atom()] | :all}
  def moving, do: @moving

  defp value(record, name) do
    case Map.get(record, name) do
      %Ash.NotLoaded{} -> :unread
      %Ash.ForbiddenField{} -> :unread
      value -> {:ok, value}
    end
  end

  @doc "The names of the fields of `record` that are not as `seen` marks them, in order; none for no marks."
  @spec changed(t() | nil, struct()) :: [String.t()]
  def changed(nil, _record), do: []

  def changed(seen, record) do
    now = of(record, Map.keys(seen))
    for name <- seen |> Map.keys() |> Enum.sort(), now[name] not in [nil, seen[name]], do: name
  end

  @doc """
  Whether the record of a step's card, which kept the tool's `"name"`, the `"record"`'s id and its marks
  (`"seen"`), is another one by now on `site_id`. False when the tool changes no record, or the record
  cannot be read. One read, for a card with a record only.
  """
  @spec other?(map(), String.t() | nil) :: boolean()
  def other?(%{"name" => name, "record" => id, "seen" => %{} = seen}, site_id)
      when is_binary(id) do
    with %{resource: resource} when is_atom(resource) and not is_nil(resource) <- Tools.of(name),
         {:ok, record} <- Ash.get(resource, id, authorize?: false, tenant: site_id) do
      changed(seen, record) != []
    else
      _not_read -> false
    end
  end

  def other?(_no_record, _site_id), do: false

  @doc """
  What the agent reads of a yes that holds no more: the fields of `resource` it may name, and what
  to do.
  """
  @spec sentence([String.t()], module()) :: String.t()
  def sentence(names, resource) do
    case public(names, resource) do
      [] ->
        plain(
          "default",
          gettext_noop(
            "The record changed after the person was asked, so nothing ran. Read it again and ask again."
          ),
          []
        )

      public ->
        plain(
          "default",
          gettext_noop(
            "The record changed after the person was asked ({$names}), so nothing ran. Read it again and ask again."
          ),
          names: Enum.join(public, ", ")
        )
    end
  end

  @doc """
  What a person reads on the card drawn again: that the record changed since it was asked, and the
  fields of `resource` it may name.
  """
  @spec told([String.t()], module()) :: String.t()
  def told(names, resource) do
    case public(names, resource) do
      [] ->
        plain(
          "default",
          gettext_noop(
            "The record changed since this was asked. What stands here now is how it is now."
          ),
          []
        )

      public ->
        plain(
          "default",
          gettext_noop(
            "Changed since this was asked: {$names}. What stands here now is how it is now."
          ),
          names: Enum.map_join(public, ", ", &String.replace(&1, "_", " "))
        )
    end
  end

  defp public(names, resource) do
    for %{public?: true, sensitive?: false, name: name} <- Info.attributes(resource),
        to_string(name) in names,
        do: to_string(name)
  end

  @doc """
  Runs `tool` (an Ash AI tool) with `args`, as `AshAi.Tools.execute/4` does. A change or a removal
  whose record is marked by `seen` runs only on that record as it was seen.
  """
  @spec run(struct(), map(), map(), t() | nil) ::
          {:ok, term(), term()} | {:error, term()}
  def run(%AshAi.Tool{action: %{type: type}} = tool, args, context, %{} = seen)
      when type in [:update, :destroy],
      do: write(tool, args, context, seen, @tries)

  def run(tool, args, context, _seen),
    do: AshAi.Tools.execute(tool, args, context, encode?: false)

  defp write(%{resource: resource} = tool, args, context, seen, tries) do
    with {:ok, record} <- Ash.get(resource, args["id"], reading(tool, context)),
         [] <- changed(seen, record),
         {:ok, written} <- record |> changeset(tool, args, context) |> written(tool) do
      {:ok, said(written, tool), written}
    else
      [_name | _more] = names -> {:error, names |> sentence(resource) |> Error.because()}
      {:error, error} -> again(error, tool, args, context, seen, tries)
    end
  rescue
    error -> {:error, AshAi.Tool.Errors.format(error)}
  end

  # Another change landed between the look and the write: looked at again.
  defp again(error, tool, args, context, seen, tries) do
    case {stale?(error), tries} do
      {true, 1} -> {:error, [] |> sentence(tool.resource) |> Error.because()}
      {true, tries} -> write(tool, args, context, seen, tries - 1)
      _refused -> {:error, AshAi.Tool.Errors.format(error)}
    end
  end

  @doc "Whether `error` says that another change landed between the read and the write (`hold/2`)."
  @spec stale?(term()) :: boolean()
  def stale?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &stale?/1)
  def stale?(error), do: is_struct(error, StaleRecord)

  defp reading(%{read_action: nil} = tool, context), do: opts(tool, context)
  defp reading(tool, context), do: [{:action, tool.read_action} | opts(tool, context)]

  defp opts(tool, context),
    do: [
      domain: tool.domain,
      actor: context[:actor],
      tenant: context[:tenant],
      context: context[:context] || %{}
    ]

  defp changeset(record, %{action: action} = tool, args, context) do
    input = args["input"] || %{}
    opts = opts(tool, context)

    changeset =
      case action.type do
        :update -> Ash.Changeset.for_update(record, action.name, input, opts)
        :destroy -> Ash.Changeset.for_destroy(record, action.name, input, opts)
      end

    changeset |> selected(tool.select) |> hold(record)
  end

  defp selected(changeset, nil), do: changeset
  defp selected(changeset, select), do: Ash.Changeset.select(changeset, select, replace?: true)

  @doc """
  The change `changeset` of `record`, taken only on the record as it was read: by its update time,
  else by its plain fields. Another change that landed since is a `StaleRecord` error (`stale?/1`).
  """
  @spec hold(Ash.Changeset.t(), struct()) :: Ash.Changeset.t()
  def hold(changeset, %resource{} = record) do
    case Enum.find(Info.attributes(resource), & &1.update_default) do
      %{name: name} ->
        held_to(changeset, name, Map.get(record, name))

      nil ->
        resource
        |> plain_fields(record)
        |> Enum.reduce(changeset, &held_to(&2, &1, Map.get(record, &1)))
    end
  end

  @plain [Ash.Type.String, Ash.Type.CiString, Ash.Type.Integer, Ash.Type.Boolean, Ash.Type.UUID]

  defp plain_fields(resource, record) do
    for %{name: name, type: type} <- held(resource, []),
        type in @plain,
        match?({:ok, _value}, value(record, name)),
        do: name
  end

  defp held_to(changeset, name, nil),
    do: Ash.Changeset.filter(changeset, Ash.Expr.expr(is_nil(^Ash.Expr.ref(name))))

  defp held_to(changeset, name, value),
    do: Ash.Changeset.filter(changeset, Ash.Expr.expr(^Ash.Expr.ref(name) == ^value))

  defp written(changeset, %{action: %{type: :update}, load: load}),
    do: Ash.update(changeset, load: load || [])

  defp written(changeset, %{action: %{type: :destroy}, load: load}),
    do: Ash.destroy(changeset, return_destroyed?: true, load: load || [])

  defp said(record, %{resource: resource, domain: domain, load: load, select: select}) do
    opts = if select, do: [load: load || [], select: select], else: [load: load || []]
    AshAi.Serializer.serialize_value(record, resource, [], domain, opts)
  end
end
