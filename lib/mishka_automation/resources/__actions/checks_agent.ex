# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ChecksAgent do
  @moduledoc """
  The body of `MishkaAutomation.Checks.Agent`'s actions, one `:step` each: plain data with fixed keys, as the
  call's actor on the call's site. What is not there and what the actor may not read are the same
  `Ash.Error.Query.NotFound`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Action.InvalidArgument
  alias Ash.Error.Query.NotFound
  alias MishkaAutomation.Evals.{CheckHealth, Packs}
  alias MishkaAutomation.{Finding, KnowledgeNote, Project, Run, Workflow}
  alias MishkaAutomation.Knowledge.{AgentWords, Lesson}
  alias MishkaAutomation.Learning.{Lessons, Week}
  alias MishkaAutomation.Scope
  alias MishkaCmsCore.Accounts.AdminSite

  @most 20
  @packs 10

  @impl true
  def run(%{arguments: args}, opts, %{actor: actor, tenant: site_id}) do
    case Scope.master?(actor) do
      true -> answer(opts[:step], args, AdminSite.acting(actor, site_id), site_id)
      false -> answer(opts[:step], args, actor, site_id)
    end
  end

  defp answer(:packs, %{from: from} = args, _actor, site_id) do
    packs = site_id |> Packs.all() |> Enum.filter(&(args[:pack] in [nil, &1.key]))
    shown = Enum.slice(packs, from, @packs)
    month = CheckHealth.month(shown, site_id)

    {:ok,
     %{
       packs: Enum.map(shown, &pack(&1, month)),
       days: CheckHealth.days(),
       next: if(length(packs) > from + @packs, do: from + @packs)
     }}
  end

  defp answer(:findings, %{from: from, state: state} = args, actor, site_id) do
    kept =
      args
      |> Map.take([:check, :workflow_id, :run_id])
      |> Map.merge(%{q: args[:words], seen: if(state == :all, do: :any, else: state)})

    found =
      Finding
      |> Ash.Query.for_read(:rows, kept, Scope.opts(actor, site_id))
      |> Ash.read!(page: [limit: @most, offset: from])

    {:ok,
     %{
       findings: Enum.map(found.results, &finding/1),
       next: if(found.more?, do: from + @most),
       note: AgentWords.data_note()
     }}
  end

  defp answer(:finding, %{id: id}, actor, site_id) do
    opts = Scope.opts(actor, site_id)

    Finding
    |> Ash.Query.for_read(:rows, %{seen: :any}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!()
    |> case do
      nil -> missing(Finding, id)
      finding -> {:ok, whole(finding)}
    end
  end

  defp answer(:week, _args, actor, _site_id) do
    {before, now} = actor |> Week.numbers() |> Map.pop!(:before)
    {:ok, %{this_week: now, week_before: before}}
  end

  defp answer(:active, args, actor, site_id) do
    with {:ok, place} <- place(args, Scope.opts(actor, site_id)) do
      %{read: read, left: left, limit: limit} =
        place
        |> Map.merge(%{site_id: site_id, step_id: args[:step_id], repository: args[:repository]})
        |> Lessons.in_reach(actor: actor)

      {:ok,
       %{
         lessons: Enum.map(read, &active/1),
         left_out: Enum.map(left, & &1.note_id),
         limit: limit,
         note: AgentWords.data_note()
       }}
    end
  end

  defp answer(:lesson, %{id: id}, actor, site_id) do
    with {:ok, %{} = note} <- lesson(id, actor, site_id),
         {tab, state} <- stands(note),
         [row | _none] <- Lessons.rows(actor, tab, ids: [id]) do
      {:ok, row |> read(note) |> Map.merge(%{state: state, note: AgentWords.data_note()})}
    else
      _none -> missing(KnowledgeNote, id)
    end
  end

  defp answer(:propose, args, actor, site_id) do
    Run
    |> Ash.Query.filter(id == ^args.run_id)
    |> Ash.Query.select([:id, :number, :workflow_id, :sandbox, :data])
    |> Ash.Query.load(version: [:definition], workflow: [:project_id, :site_id])
    |> Ash.read_one(Scope.opts(actor, site_id))
    |> case do
      {:ok, %{} = run} -> run |> Lesson.suggest(args, actor) |> proposed()
      _none -> missing(Run, args.run_id)
    end
  end

  defp proposed({:ok, %{id: id}, said}),
    do: {:ok, %{id: id, state: "proposed", already_there: said == :there, waits_for: "a person"}}

  defp proposed({:error, field, sentence}),
    do: {:error, InvalidArgument.exception(field: field, message: sentence)}

  # A place is one the person may read: a workflow with its project, a project, or the site alone.
  defp place(%{workflow_id: id}, opts) when is_binary(id) do
    Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :project_id])
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{} = workflow} -> {:ok, %{workflow_id: id, project_id: workflow.project_id}}
      _none -> missing(Workflow, id)
    end
  end

  defp place(%{step_id: step_id}, _opts) when is_binary(step_id),
    do:
      {:error,
       InvalidArgument.exception(
         field: :workflow_id,
         message: gettext("Name the workflow of the step.")
       )}

  defp place(%{project_id: id}, opts) when is_binary(id) do
    Project
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id])
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{}} -> {:ok, %{project_id: id}}
      _none -> missing(Project, id)
    end
  end

  defp place(%{repository: name}, _opts) when is_binary(name),
    do:
      {:error,
       InvalidArgument.exception(
         field: :project_id,
         message: gettext("Name the project the repository is worked on in.")
       )}

  defp place(_site, _opts), do: {:ok, %{}}

  defp missing(resource, id),
    do: {:error, NotFound.exception(resource: resource, primary_key: %{id: id})}

  ## The words of each

  defp pack(pack, month),
    do: %{
      key: pack.key,
      name: pack.name,
      on: is_nil(pack.off),
      profile: pack.profile,
      checks: Enum.map(pack.checks, &check(&1, pack, month[{pack.key, &1.id}]))
    }

  defp check(check, pack, numbers) do
    numbers
    |> Kernel.||(CheckHealth.none())
    |> Map.take([:asked, :failed, :repaired, :found, :overruled])
    |> Map.merge(%{
      id: Packs.entry(pack.key, check.id),
      name: check.name,
      about: check.about,
      from: check.from,
      when_fails: check.when_fails,
      security: check.security
    })
  end

  defp finding(finding) do
    repair = finding.repair || %{}

    %{
      id: finding.id,
      check: finding.check_name,
      said: finding.said,
      place: finding.place,
      state: state(finding),
      workflow_id: finding.workflow_id,
      workflow: finding.workflow && finding.workflow.name,
      step: finding.step_id,
      run_id: finding.last_run_id,
      run: finding.last_run && finding.last_run.number,
      times: finding.times,
      fixed_in_round: repair[:passed_in],
      last_at: finding.last_at
    }
  end

  defp whole(finding) do
    rounds = (finding.repair || %{})[:rounds] || []

    finding
    |> finding()
    |> Map.merge(%{
      about: finding.about,
      rounds: Enum.map(rounds, &%{round: &1.round, status: &1.status, said: &1.reason}),
      security: finding.security,
      known_why: finding.known_why,
      keeps_the_run: finding.keeps,
      note: AgentWords.data_note()
    })
  end

  defp state(%{state: :over, over_why: :fixed}), do: :fixed
  defp state(%{stands: true, seen: seen}), do: seen
  defp state(_over), do: :ended

  defp lesson(id, actor, site_id) do
    KnowledgeNote
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(id == ^id and kind == :lesson)
    |> Ash.Query.select([:id, :title, :state, :about_step_id])
    |> Ash.read_one()
  end

  defp active(lesson),
    do: %{id: lesson.note_id, version: lesson.version, reach: lesson.reach, text: lesson.text}

  defp stands(%{state: :needs_approval}), do: {:proposed, :proposed}
  defp stands(%{state: :fresh}), do: {:active, :active}
  defp stands(%{state: :old}), do: {:retired, :retired}
  defp stands(_other), do: nil

  defp read(row, note) do
    %{
      id: row.id,
      text: row.text,
      from: row.source,
      workflow_id: row.workflow_id,
      workflow: row.workflow,
      step: note.about_step_id,
      reach: row[:place],
      read_by: row[:read_by],
      why_retired: row[:why],
      trial: row[:tried] && Map.take(row.tried, [:line, :compared?]),
      approved_first_time: row[:effect] && effect(row.effect)
    }
  end

  defp effect(%{before: {good_before, before}, since: {good, since}}),
    do: %{before: %{approved: good_before, of: before}, since: %{approved: good, of: since}}
end
