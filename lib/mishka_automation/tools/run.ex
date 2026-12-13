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
  only the records made since then (`inserted_at`).

  ## Answers

    * `{:ok, {:read, records, count}}`: a read, at most `limit` of its `count` records;
    * `{:ok, record}`, `{:ok, value}` or `:ok`: what the action answered;
    * `{:error, error}`: the action's error, or a sentence.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  @type bounds :: %{optional(:since) => String.t() | nil, optional(:limit) => pos_integer()}
  @type answer ::
          {:ok, {:read, [struct()], non_neg_integer()}} | {:ok, term()} | :ok | {:error, term()}

  @doc "Runs `tool`'s action with `args` and `opts`, see the moduledoc."
  @spec call(MishkaAutomation.Tools.t() | map(), map(), keyword(), bounds()) :: answer()
  def call(tool, args, opts, bounds \\ %{}) do
    case Ash.Resource.Info.action(tool.resource, tool.action) do
      %{type: :read} ->
        read(tool, args, opts, Map.get(bounds, :since) || "", Map.get(bounds, :limit) || 50)

      %{type: type} ->
        called(type, tool, args, opts)

      nil ->
        {:error,
         plain("default", gettext_noop("The tool {$name} has no action to call."),
           name: tool.name
         )}
    end
  end

  defp read(tool, args, opts, since, limit) do
    query = Ash.Query.for_read(tool.resource, tool.action, args, opts)

    with {:ok, query} <- since(query, tool.resource, since),
         {:ok, read} <- query |> Ash.Query.limit(limit + 1) |> Ash.read(opts) do
      read |> listed() |> counted(query, limit, opts)
    end
  end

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
        {:error, plain("default", gettext_noop("Since is not a time: {$since}"), since: text)}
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
end
