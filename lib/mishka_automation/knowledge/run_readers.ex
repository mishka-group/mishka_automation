# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.RunReaders do
  @moduledoc """
  Who a run's Knowledge steps read and write as (#241): the reader of the step
  (`MishkaAutomation.Knowledge.Reader`, the run's person with the run's project, workflow, run
  and step) and what the workflow names (`MishkaAutomation.Workflow.Definition.Knowledge`: the
  memories it reads and the one it writes), with the run's origin for what it writes.

  `for_step/2` makes them once for each job of a durable run and keeps them in a public ETS table,
  under the job's process that lends the run's person to its steps
  (`MishkaAutomation.Engine.Actor.lend/3`) and the permissions that person holds: every later
  search of the job, each of a Lua script's `knowledge.search` calls included, reads no memory
  again. Each job loads its person anew, so a person whose permissions changed gets a new reader,
  and a kept reader never outlives the job. This server only
  watches the jobs and drops a job's readers when it ends, however it ends; nothing calls it on
  the way to a search.

  A memory run has no job to lend its person and no run row: its reader is made at each step,
  with no run (so nothing is kept as the run's reads) and the workflow's choice from the memory
  plan (`:knowledge` in the step's context). A step outside a run (a Test run in the Builder)
  reads on the site with no run's scopes.

  A run reads the memories of the site (the Site memory, a memory made for the whole site) and of
  its own project, never another project's, whatever else its person may read: "an admin adds a
  memory for one project, a workflow of that project reads it, and a workflow of another project
  cannot".

  A run is shared work: its project's people read what it found and what it wrote. So a run
  reads no personal note, not even of the person who started it (ADR 0037): its reader is made
  with `personal: false`, which search turns into a filter before ranking, and it holds no
  personal memory (notebook), so Search Knowledge, Keep a note's choice of memory and a Lua
  script's `knowledge.search` inside a run never reach one. A person's
  personal notes are found by that person's own searches alone: the Knowledge page, their own
  agent key over the hub, a Lua script they test outside a run (a Test run in the Builder, read
  with no run, below).

  The step's own try (its step run, scope, visit, attempt and who started the run) goes in the
  reader's `call`, so what a search embeds is kept as that try's
  (`MishkaAutomation.Knowledge.Reader.who/1`).

  A run that a chat message started reads for whoever wrote it (`MishkaAutomation.Channels.Asker`): as a
  signed-out visitor for a guest or in a room others read, as the linked person in a private chat. What a
  step keeps, it keeps as the run's person (`to_keep/2`).

  Making one reads the run with its workflow and version (a sandbox run's draft), the memories the
  person may read, and those of them the run's project reaches: a few queries for each job.

  ## Telemetry

  `[:mishka_cms, :automation_knowledge, :run_reader]` (`event/0`), `%{count: 1}` with `:site_id`,
  `:run_id` and `:kept` (`true` when the job's reader was used again, `false` when it was made).
  """

  use GenServer
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Channels.Asker
  alias MishkaAutomation.Engine.{Actor, Origin}
  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.{KnowledgeMemory, Run, Workflow}
  alias MishkaCmsCore.Accounts.User

  @table __MODULE__
  @call [:step_run_id, :scope, :visit, :attempt, :started_by_kind, :group_budgets]
  @event [:mishka_cms, :automation_knowledge, :run_reader]

  @typedoc "What a step reads and writes as."
  @type made :: %{
          reader: Reader.t(),
          knowledge: %{reads: [String.t()], writes: String.t() | nil},
          origin: Origin.t() | nil
        }

  @doc "The event of a reader made or used again, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{}}
  end

  @doc """
  The reader, the workflow's Knowledge choice and the origin of the step a step type's `context`
  names (`:run_id`, `:step_id`, `:site_id`, `:actor`, and `:memory`, `:origin`, `:knowledge` in a
  memory run), its searches logged as `caller` (`:step`, or `:lua` for a script's own call). A
  sentence when the run has no person to act as.
  """
  @spec for_step(map(), atom()) :: {:ok, made()} | {:error, String.t()}
  def for_step(context, caller \\ :step)

  def for_step(%{actor: nil}, _caller), do: {:error, gettext("The run has no person to act as.")}

  def for_step(%{memory: true, actor: actor, site_id: site_id} = context, caller) do
    workflow_id = get_in(context, [:origin, :workflow_id])

    with {:ok, workflow} <- Ash.get(Workflow, workflow_id, tenant: site_id, authorize?: false),
         {:ok, reader} <-
           Reader.new(actor,
             site_id: site_id,
             project_id: workflow.project_id,
             workflow_id: workflow.id,
             step_id: context[:step_id],
             caller: caller,
             personal: false,
             visitor: context[:started_by_kind] == :chat,
             call: in_memory(context)
           ) do
      told(site_id, nil, false)

      {:ok,
       %{
         reader: in_project(reader),
         knowledge: chosen(context[:knowledge]),
         origin: context[:origin]
       }}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _error} -> {:error, gettext("The workflow of this run is gone.")}
    end
  end

  def for_step(%{run_id: run_id} = context, caller) when is_binary(run_id),
    do: in_run(context, caller, :asker)

  def for_step(%{actor: actor, site_id: site_id}, caller) when is_binary(site_id) do
    with {:ok, reader} <- Reader.new(actor, site_id: site_id, caller: caller),
         do: {:ok, %{reader: reader, knowledge: chosen(nil), origin: nil}}
  end

  def for_step(_context, _caller), do: {:error, gettext("Knowledge is read only inside a run.")}

  @doc """
  As `for_step/2`, for a step that keeps something: always the run's person, also in a run that a chat
  message started, which reads for whoever wrote it.
  """
  @spec to_keep(map(), atom()) :: {:ok, made()} | {:error, String.t()}
  def to_keep(context, caller \\ :step)

  def to_keep(%{memory: true} = context, caller), do: for_step(context, caller)

  def to_keep(%{run_id: run_id, actor: %{}} = context, caller) when is_binary(run_id),
    do: in_run(context, caller, :owner)

  def to_keep(context, caller), do: for_step(context, caller)

  @doc """
  The memories the workflow of the run of a step's `context` names for its searches, none for every one its person may
  read: an agent's own searches are kept to them (`MishkaAutomation.Hub.Caller`). One query, none in a memory run.
  """
  @spec named_reads(map()) :: [String.t()]
  def named_reads(%{memory: true} = context), do: chosen(context[:knowledge]).reads

  def named_reads(%{run_id: run_id, site_id: site_id}) when is_binary(run_id) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:id])
    |> Ash.Query.calculate(
      :knowledge,
      :map,
      # A sandbox run has no version: it runs the workflow's draft.
      Ash.Expr.expr(
        if is_nil(version_id) do
          fragment("(? -> 'knowledge')", workflow.draft)
        else
          fragment("(? -> 'knowledge')", version.definition)
        end
      )
    )
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&chosen(&1 && &1.calculations.knowledge).reads)
  end

  def named_reads(_context), do: []

  defp in_run(%{run_id: run_id, actor: %{id: actor_id} = actor} = context, caller, as) do
    job = Actor.lender(run_id, actor_id)

    with {:ok, made} <- kept_or_made(job, {run_id, as}, actor, context[:site_id]) do
      reader = %{
        made.reader
        | step_id: context[:step_id],
          caller: if(context[:trial], do: :eval, else: caller),
          call: call(context)
      }

      {:ok, %{made | reader: reader}}
    end
  end

  # A trial of an eval suite reads what its workflow reads, and no budget of the workflow pays for it.
  defp call(%{trial: id} = context) when is_binary(id),
    do:
      context
      |> Map.take(@call -- [:started_by_kind, :group_budgets])
      |> Map.put(:workflow_id, nil)

  defp call(context), do: Map.take(context, @call)

  # A memory run has no row, so its calls name none, but the budget of a group is the run's: they
  # count together under the id the run spends as. Each step call has a scope of its own, since
  # nothing of the run is kept that would run it again.
  defp in_memory(%{group_budgets: [_budget | _more], spends_as: id} = context),
    do: context |> Map.take(@call) |> Map.merge(%{run_id: id, scope: Ecto.UUID.generate()})

  defp in_memory(context), do: Map.take(context, @call)

  defp kept_or_made(nil, run, actor, site_id), do: made(run, actor, site_id)

  defp kept_or_made(owner, {run_id, _as} = run, actor, site_id) do
    key = {run, actor.id, owner, :erlang.phash2(Map.get(actor, :permissions))}

    case :ets.lookup(@table, key) do
      [{^key, made}] ->
        told(made.reader.site_id, run_id, true)
        {:ok, made}

      [] ->
        with {:ok, made} <- made(run, actor, site_id) do
          :ets.insert(@table, {key, made})
          GenServer.cast(__MODULE__, {:watch, owner, key})
          {:ok, made}
        end
    end
  end

  defp made({run_id, as}, actor, site_id) do
    with {:ok, run} <-
           Ash.get(Run, run_id,
             tenant: site_id,
             authorize?: false,
             load: [:version, workflow: [:project_id]]
           ),
         asker = as == :asker && Asker.of(run),
         {:ok, reader} <-
           Reader.new(if(is_struct(asker, User), do: asker, else: actor),
             visitor: asker == :guest,
             site_id: run.site_id,
             project_id: run.workflow.project_id,
             workflow_id: run.trial_of_id || run.workflow_id,
             run_id: run.id,
             personal: false
           ) do
      told(run.site_id, run.id, false)

      {:ok,
       %{reader: in_project(reader), knowledge: chosen(named(run)), origin: Origin.of_run(run)}}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _error} -> {:error, gettext("The run is gone.")}
    end
  end

  # A run reads the memories of the site and its own project's, never another project's and never
  # a personal one, whatever the person may read elsewhere: one query over the ids the reader
  # already holds.
  defp in_project(%Reader{memory_ids: []} = reader), do: reader

  defp in_project(%Reader{memory_ids: ids, project_id: project_id} = reader) do
    kept =
      KnowledgeMemory
      |> Ash.Query.filter(
        id in ^ids and kind != :personal and (is_nil(project_id) or project_id == ^project_id)
      )
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: reader.site_id, authorize?: false)
      |> Enum.map(& &1.id)

    %{reader | memory_ids: kept}
  end

  # A sandbox run has no version: it runs the workflow's draft.
  defp named(%{version: %{definition: definition}}), do: definition["knowledge"]
  defp named(%{workflow: %{draft: %{} = draft}}), do: draft["knowledge"]
  defp named(_run), do: nil

  # A definition is JSON: its keys are strings.
  defp chosen(%{} = knowledge),
    do: %{reads: List.wrap(knowledge["reads"]), writes: knowledge["writes"]}

  defp chosen(_none), do: %{reads: [], writes: nil}

  defp told(site_id, run_id, kept),
    do: :telemetry.execute(@event, %{count: 1}, %{site_id: site_id, run_id: run_id, kept: kept})

  @impl true
  def handle_cast({:watch, owner, key}, watched) do
    new_watched =
      case watched do
        %{^owner => keys} ->
          %{watched | owner => [key | keys]}

        _new ->
          Process.monitor(owner)
          Map.put(watched, owner, [key])
      end

    {:noreply, new_watched}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, owner, _reason}, watched) do
    {keys, new_watched} = Map.pop(watched, owner, [])
    Enum.each(keys, &:ets.delete(@table, &1))
    {:noreply, new_watched}
  end
end
