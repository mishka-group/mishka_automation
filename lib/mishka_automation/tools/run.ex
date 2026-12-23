# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Run do
  @moduledoc """
  Runs one tool's Ash action for a workflow's tool step (`MishkaAutomation.StepType.ToolCall`),
  with the step's flat arguments. The MCP hub's door (`MishkaAutomation.Hub.Call`) runs a tool as
  the Ash AI tool its `describe_tool` schema describes instead, so a client sends what it was
  told; both run the same action with the same person, site and policies.

  `opts` are the call's Ash options (`actor`, `tenant`, `context`), handed to every query and
  change: the action's own policies decide, as for the person themselves. An update or a removal
  names its record by `"id"` in `args`; the record is read with the same options, so one the
  person may not see is not found.

  A read is bounded: at most `limit` records (50 unless given), with one more read to tell
  whether there are more, and only then are they counted. With `since` (an ISO 8601 time) it reads
  only the records made since then, with `older_than_days` only the ones older than that, and with
  `order` (`"newest"` or `"oldest"`) in that order; each goes by `inserted_at`, or by the time `by`
  names: `updated_at`, or a public one of the resource.

  ## Answers

    * `{:ok, {:read, records, count}}`: a read, at most `limit` of its `count` records;
    * `{:ok, record}`, `{:ok, value}` or `:ok`: what the action answered;
    * `{:error, error}`: the action's error, or a sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [ref: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Resource.Info

  @type bounds :: %{
          optional(:since) => String.t() | nil,
          optional(:by) => String.t() | nil,
          optional(:older_than_days) => pos_integer() | nil,
          optional(:order) => String.t() | nil,
          optional(:limit) => pos_integer()
        }
  @type answer ::
          {:ok, {:read, [struct()], non_neg_integer()}} | {:ok, term()} | :ok | {:error, term()}

  @doc """
  `args` as `tool`'s action will save them, for a card a person says yes to: what the action's types
  and changes make of each before anything is written, so a slug reads `my-first-post` where the
  step hands "My First Post". It builds the action's changeset as a form does while it is typed,
  and writes nothing; an update reads its record first, with the same `opts`. A value the action
  does not take, one its type refuses, and every value of a tool that is no create or update come
  back as they are. What the action makes by itself is not among them.
  """
  @spec saved(MishkaAutomation.Tools.t() | map(), map(), keyword()) :: map()
  def saved(tool, args, opts) do
    with %{type: type} = action when type in [:create, :update] <- action(tool),
         %Ash.Changeset{} = changeset <- changeset(type, tool, args, opts) do
      Map.new(args, fn {name, value} -> {name, taken(changeset, action, name, value)} end)
    else
      _nothing_saved -> args
    end
  end

  defp action(%{resource: resource, action: name}) when is_atom(resource) and resource != nil,
    do: Info.action(resource, name)

  defp action(_no_action), do: nil

  defp changeset(:create, tool, args, opts),
    do: Ash.Changeset.for_create(tool.resource, tool.action, args, opts)

  defp changeset(:update, tool, args, opts) do
    {id, args} = Map.pop(args, "id")

    with {:ok, record} <- Ash.get(tool.resource, id, opts),
         do: Ash.Changeset.for_update(record, tool.action, args, opts)
  end

  defp taken(changeset, action, name, value) do
    refused = Enum.map(changeset.errors, &to_string(Map.get(&1, :field)))

    cond do
      name in refused -> value
      key = Enum.find(action.accept, &(to_string(&1) == name)) -> attribute(changeset, key, value)
      true -> value
    end
  end

  defp attribute(changeset, key, value),
    do: changeset |> Ash.Changeset.get_attribute(key) |> readable(value)

  # A value a person can read, else the one the step hands on (a file, an embedded record).
  defp readable(saved, _given) when is_binary(saved) or is_number(saved) or is_boolean(saved),
    do: saved

  defp readable(nil, given), do: given
  defp readable(saved, _given) when is_atom(saved), do: Atom.to_string(saved)

  defp readable(saved, given) when is_struct(saved),
    do: if(String.Chars.impl_for(saved), do: to_string(saved), else: given)

  defp readable([_one | _more] = saved, given),
    do: if(Enum.all?(saved, &(is_binary(&1) or is_number(&1))), do: saved, else: given)

  defp readable(_saved, given), do: given

  @doc "Runs `tool`'s action with `args` and `opts`, see the moduledoc."
  @spec call(MishkaAutomation.Tools.t() | map(), map(), keyword(), bounds()) :: answer()
  def call(tool, args, opts, bounds \\ %{}) do
    case Info.action(tool.resource, tool.action) do
      %{type: :read} ->
        read(tool, args, opts, bounds)

      %{type: type} ->
        called(type, tool, args, opts)

      nil ->
        {:error,
         plain("default", gettext_noop("The tool {$name} has no action to call."),
           name: tool.name
         )}
    end
  end

  defp read(tool, args, opts, bounds) do
    limit = Map.get(bounds, :limit) || 50

    with {:ok, query} <-
           tool.resource
           |> Ash.Query.for_read(tool.action, args, opts)
           |> bounded(tool.resource, bounds),
         {:ok, read} <- query |> Ash.Query.limit(limit + 1) |> Ash.read(opts) do
      read |> listed() |> counted(query, limit, opts)
    end
  end

  defp listed(%{results: records}) when is_list(records), do: records
  defp listed(records), do: records

  # The bounds that go by a time of the records; a tool whose records do not keep it is refused.
  defp bounded(query, resource, bounds) do
    since = Map.get(bounds, :since) || ""
    days = Map.get(bounds, :older_than_days)
    order = Map.get(bounds, :order) || ""

    case {since, days, order} do
      {"", nil, ""} ->
        {:ok, query}

      _by_time ->
        with {:ok, time} <- time(resource, Map.get(bounds, :by) || "inserted_at"),
             {:ok, query} <- since(query, time, since) do
          {:ok, query |> older(time, days) |> ordered(time, order)}
        end
    end
  end

  defp time(resource, name) do
    case Info.attribute(resource, name) do
      %{name: time} when time in [:inserted_at, :updated_at] ->
        {:ok, time}

      %{public?: true, name: time, type: type}
      when type in [Ash.Type.DateTime, Ash.Type.UtcDatetime, Ash.Type.UtcDatetimeUsec] ->
        {:ok, time}

      _no_time ->
        {:error,
         plain(
           "default",
           gettext_noop("This tool's records keep no time {$name}, so it cannot go by it."),
           name: name
         )}
    end
  end

  defp since(query, _time, ""), do: {:ok, query}

  defp since(query, time, text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} ->
        {:ok, Ash.Query.filter(query, ^ref(time) >= ^at)}

      {:error, _bad} ->
        {:error, plain("default", gettext_noop("Since is not a time: {$since}"), since: text)}
    end
  end

  defp older(query, _time, nil), do: query

  defp older(query, time, days) do
    at = DateTime.add(DateTime.utc_now(), -days, :day)
    Ash.Query.filter(query, ^ref(time) < ^at)
  end

  # Over the order the tool's own read has.
  defp ordered(query, time, "newest"), do: query |> Ash.Query.unset(:sort) |> sort(time, :desc)
  defp ordered(query, time, "oldest"), do: query |> Ash.Query.unset(:sort) |> sort(time, :asc)
  defp ordered(query, _time, _as_read), do: query

  defp sort(query, time, direction), do: Ash.Query.sort(query, [{time, direction}])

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
end
