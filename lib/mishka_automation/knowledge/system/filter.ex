# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.System.Filter do
  @moduledoc """
  The reader's filter as plain data, for a memory system that is not Postgres
  (`MishkaAutomation.Knowledge.System`): the same rule the piece's Ash policy runs as SQL
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`) and the search adds
  (`MishkaAutomation.Knowledge.Search.base/2`), written so a store can turn it into its own
  query. A piece passes when all of these hold:

    * its `memory_id` is one of `memory_ids`, the memories of this system the search reads,
      among the ones the reader may read (already the memory's own rule);
    * its `reach` is empty, or shares a tag with `tags`;
    * its scope: `site` always; `personal` only when its `owner_id` is `actor_id` and `personal`
      is true (false for a run or an eval suite, which read no personal note); `project`,
      `workflow`, `run` and `step` when its `project_id` is one of `project_ids` (the reader's
      projects), or for every project when `wide` (a master or a holder of all of Automation);
    * for a reader of a run (`rungs` not nil), a personal piece, or one that matches a rung:
      a map of the fields it must equal, such as `%{scope: :step, run_id: ..., step_id: ...}`.

  `match?/2` is the rule in Elixir: what a store in memory runs, what Knowledge checks a store's
  answer with, and what `MishkaAutomation.Test.KnowledgeSystemCase` asserts.
  """

  require Ash.Query

  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.Resources.Checks.KnowledgeReach

  @enforce_keys [:site_id, :memory_ids, :actor_id]
  defstruct [
    :site_id,
    :actor_id,
    memory_ids: [],
    tags: [],
    wide: false,
    personal: true,
    project_ids: [],
    rungs: nil
  ]

  @typedoc "The reader's filter."
  @type t :: %__MODULE__{
          site_id: String.t(),
          actor_id: String.t(),
          memory_ids: [String.t()],
          tags: [String.t()],
          wide: boolean(),
          personal: boolean(),
          project_ids: [String.t()],
          rungs: [map()] | nil
        }

  @ladder [:step, :run, :workflow, :project, :site]
  @projects [:project, :repository, :workflow, :run, :step]

  @doc """
  The filter of `reader` over `memory_ids`, out to the scope `widest` for a reader of a run. A
  reader that is not wide makes one read, of its projects.
  """
  @spec new(Reader.t(), [String.t()], atom()) :: t()
  def new(%Reader{} = reader, memory_ids, widest \\ :site) do
    wide = KnowledgeReach.wide?(reader.actor)

    %__MODULE__{
      site_id: reader.site_id,
      actor_id: reader.actor.id,
      memory_ids: memory_ids,
      tags: reader.tags,
      wide: wide,
      personal: reader.personal,
      project_ids: if(wide, do: [], else: projects(reader)),
      rungs: if(Reader.in_run?(reader), do: rungs(reader, widest))
    }
  end

  defp projects(reader) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(user_id == ^reader.actor.id)
    |> Ash.Query.select([:project_id])
    |> Ash.read!(tenant: reader.site_id, authorize?: false)
    |> Enum.map(& &1.project_id)
  end

  defp rungs(reader, widest) do
    allowed = Enum.take(@ladder, Enum.find_index(@ladder, &(&1 == widest)) + 1)
    for scope <- allowed, rung = rung(scope, reader), rung != nil, do: rung
  end

  defp rung(:step, %{run_id: run, step_id: step}) when is_binary(run) and is_binary(step),
    do: %{scope: :step, run_id: run, step_id: step}

  defp rung(:run, %{run_id: run}) when is_binary(run), do: %{scope: :run, run_id: run}

  defp rung(:workflow, %{workflow_id: workflow}) when is_binary(workflow),
    do: %{scope: :workflow, workflow_id: workflow}

  defp rung(:project, %{project_id: project}) when is_binary(project),
    do: %{scope: :project, project_id: project}

  defp rung(:site, _reader), do: %{scope: :site}
  defp rung(_scope, _reader), do: nil

  @doc "Whether `piece` passes `filter` (see the moduledoc)."
  @spec match?(t(), map()) :: boolean()
  def match?(%__MODULE__{} = filter, piece) do
    Map.get(piece, :memory_id) in filter.memory_ids and reach?(filter, piece) and
      scope?(filter, piece) and ladder?(filter, piece)
  end

  defp reach?(filter, piece) do
    case Map.get(piece, :reach) || [] do
      [] -> true
      tags -> Enum.any?(tags, &(&1 in filter.tags))
    end
  end

  defp scope?(filter, %{scope: :personal} = piece),
    do: filter.personal and Map.get(piece, :owner_id) == filter.actor_id

  defp scope?(_filter, %{scope: :site}), do: true
  defp scope?(%{wide: true}, %{scope: scope}) when scope in @projects, do: true

  defp scope?(filter, %{scope: scope} = piece) when scope in @projects,
    do: Map.get(piece, :project_id) in filter.project_ids

  defp scope?(_filter, _piece), do: false

  defp ladder?(%{rungs: nil}, _piece), do: true
  defp ladder?(_filter, %{scope: :personal}), do: true

  defp ladder?(%{rungs: rungs}, piece),
    do:
      Enum.any?(rungs, fn rung ->
        Enum.all?(rung, fn {key, value} -> Map.get(piece, key) == value end)
      end)
end
