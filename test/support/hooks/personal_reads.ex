# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.PersonalReads do
  @moduledoc """
  A step type as an extension would write it, which reads the rows its settings name as the person
  its run acts for and passes nothing else: not the origin of its run (`Origin.opts/2`), as code
  that forgot it would not. `found/4` is what it does, for a test to do it by hand.
  """

  defmodule Settings do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :ids, map(), default: %{}
    end
  end

  use MishkaAutomation.StepType,
    key: "test.personal_reads",
    label: "Read what is mine",
    summary: "Reads the rows it names, every way a read can ask for one.",
    kind: :tool,
    effect: :none,
    outcomes: ["ok"],
    memory: true,
    settings: Settings

  require Ash.Query

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteVersion,
    KnowledgeShareRequest,
    KnowledgeSource
  }

  @impl Jido.Action
  def run(%{settings: %{ids: ids}}, context) do
    ids = Map.new(ids, fn {name, id} -> {Module.concat([name]), id} end)
    {:ok, %{outcome: "ok", output: %{"found" => found(ids, context.actor, context.site_id)}}}
  end

  # A relation of a row to the thing of the person it is of.
  @through %{
    KnowledgeMemory => [:notes, :items],
    KnowledgeNote => [:versions, :memory, :reads, :share_requests],
    KnowledgeNoteVersion => [:note],
    KnowledgeItem => [:note, :memory],
    KnowledgeShareRequest => [:note],
    KnowledgeSource => [:memory, :entries]
  }

  @doc """
  The ways that answer something of the rows `ids` (a resource with the id of one of its rows) to
  `actor` on `site_id`, as "KnowledgeNote read".
  """
  @spec found(map(), map(), String.t(), keyword()) :: [String.t()]
  def found(ids, actor, site_id, opts \\ []) do
    opts = Keyword.merge(opts, actor: actor, tenant: site_id)

    Enum.sort(
      for {resource, id} <- ids,
          {way, true} <- ways(resource, id, opts) ++ through(resource, id, opts),
          do: "#{name(resource)} #{way}"
    )
  end

  @doc "The resources of `ids` whose row `actor` does not read by its id."
  @spec missed(map(), map(), String.t()) :: [String.t()]
  def missed(ids, actor, site_id) do
    found = found(ids, actor, site_id)
    for {resource, _id} <- ids, "#{name(resource)} read" not in found, do: name(resource)
  end

  defp ways(resource, id, opts) do
    query = Ash.Query.filter(resource, id == ^id)

    [
      {"read", match?({:ok, [_row | _more]}, Ash.read(query, opts))},
      {"get", match?({:ok, %{id: ^id}}, Ash.get(resource, id, opts))},
      {"list", listed?(resource, id, opts)},
      {"count", match?({:ok, count} when count > 0, Ash.count(query, opts))},
      {"exists", match?({:ok, true}, Ash.exists(query, opts))},
      {"aggregate",
       match?(
         {:ok, %{rows: [_id | _more]}},
         Ash.aggregate(query, {:rows, :list, field: :id}, opts)
       )}
    ]
  end

  defp listed?(resource, id, opts) do
    case Ash.read(resource, opts) do
      {:ok, rows} -> Enum.any?(rows, &(&1.id == id))
      {:error, _refused} -> false
    end
  end

  # What a row's relation answers of it: loaded, and as a yes or no in a filter.
  defp through(resource, id, opts) do
    for relation <- Map.get(@through, resource, []) do
      loaded =
        case Ash.load(struct(resource, own(resource, id, opts)), relation, opts) do
          {:ok, row} -> Map.get(row, relation) not in [nil, []]
          {:error, _refused} -> false
        end

      {"load #{relation}", loaded}
    end
  end

  # The row as another read would hand it on, with the ids its relations go by.
  defp own(resource, id, opts) do
    resource
    |> Ash.get!(id, tenant: opts[:tenant], authorize?: false)
    |> Map.from_struct()
  end

  defp name(resource), do: resource |> Module.split() |> List.last()
end

defmodule MishkaAutomation.Test.Hooks.PersonalReads do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.PersonalReads]}}
end
