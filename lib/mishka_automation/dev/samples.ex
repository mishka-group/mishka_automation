# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.Samples do
  @moduledoc """
  Automation's sample data on a development site (`MishkaAutomation.Hooks.Seed`, part `samples`):
  the people, projects and workflows of `MishkaAutomation.Dev.SampleWorkflows`, each workflow with
  its versions, its trigger, its runs over the last two weeks and its decision cards, so every
  page of Automation is full and each state the pages draw can be opened.

  ## Through the actions

  Every row is made by the resource's own action through `MishkaAutomation.Dev.Generator`, as
  the person who would make it: the people are
  the core's role accounts (`MishkaCmsCore.Dev.Seeds.seed_role_accounts/2`); a master makes the
  projects, gives the people their roles and makes the workflows, starts the runs of a workflow
  that runs by itself, lowers a level and archives; a workflow's owner, a publisher of its project,
  publishes it (a new version for each change note, after `save_draft`), starts its runs by hand,
  answers its cards (approved, rejected, sent back for changes) and pauses it (`MishkaAutomation.Scope`). A run is stopped with
  `:cancel` and started again from its failed step with `:start_from`. On the Decisions page's
  workflows the people answer their cards themselves, after the card waited a while, give a card
  to someone else (`:give`) and take it back (`:take_back`); a card nobody answers is reminded
  (`:remind`) and ended (`:expire`), as the engine's triggers do.

  The engine runs every run. The seed runs the engine's queued jobs itself
  (`MishkaAutomation.Test.Engine.drain/1`) and reads each run again until it stops moving, since a
  running server of the same database may take a job first. A wait for its time (a delay step, the
  pause before a step's next try) is left to the engine's scheduler, as in production.

  ## Connections, rules and signals

  The site's sample connections (`MishkaAutomation.Dev.SampleWorkflows.connections/0`) are made
  before the workflows, since a publish refuses a step whose connection the site does not have,
  with `:create` as the master, then used (`:used`) so each shows its state: in use, refused by the
  service, paused, or ending in a few days (one is left never used); the last use is moved back by
  the sample's age. The workflows that name a connection in an HTTP step are not run (a sample
  run would send a sample secret to a real service): their calls are kept as the step keeps them
  (`MishkaAutomation.ConnectionCall`'s `:record`, sorted as `MishkaAutomation.Connection.Calls.record/4`
  sorts a call, from `SampleWorkflows.connection_calls/0`), with one test by the master, and moved
  back over the last day. Every
  workflow made now that waits on a webhook, a CMS event or a named signal is fired once through
  `MishkaAutomation.fire_trigger/3`, so the Triggers part lists real signals; a workflow that runs
  in memory is not, since its runs keep no rows to settle. The site's sample
  blocklist (`MishkaAutomation.Dev.SampleWorkflows.block_rules/0`) is added by the master once
  "Remove unused libraries" is live and before it runs: a workflow whose tool the site never allows
  is not published, and one that is live already stays live and is refused at the step. On a site
  that never allows the tool before the sample is there (`MishkaAutomation.Tools.Stopped`), that
  sample is not made. The master also names the site
  among the sites that may run workflows in memory (`MishkaAutomation.Memory.sites_key/0`) before
  any workflow is made, so "Route a payment event" can be published in memory.

  ## Knowledge

  The site gets the memories every site has (`MishkaAutomation.Knowledge.ensure_memories/1`), then
  notes through `Generator.knowledge_note/1` as the master: five in the Site memory (three pricing
  tables, each newer one replacing the one before, which is marked old, so "Nothing is
  overwritten" has a trail) and three in the Content project's memory (a lesson, an article, a
  chat message). A note already there by its title is left as it is.

  ## Spend

  A month of model and tool calls of the first workflows, and the site's month and day budgets
  (`MishkaAutomation.Dev.SpendSamples`).

  ## The dates

  The engine stamps everything it writes with the time it runs, so a run made today says today.
  The one thing written around the actions is the date: a card that waits before it is answered,
  or ends, has its run moved back by as long (`{:answer, who, seconds, answer}`, `{:age, seconds}`,
  `:expire`), and once a workflow's runs are made, its
  older runs (a sample's `history`) are moved back over the last fourteen days, each with its step
  runs, cards, branches and journal by the same amount (`backdate/3`), and its versions and the
  day it was made back before them. Its newest runs (`now`) stay where they are. An open card
  moved back has its `:expire` job moved to its new end, so it ends then, as the engine would.

  ## Again

  Running it again adds nothing: a person, a project or a membership already there is reused, and
  a workflow or a connection whose name is already on the site is left as it is. To make the
  samples again, `clear/2` first. `renew/2` brings the ones a site has already to what the seed makes
  now, where their steps read what their start does not hand, and adds nothing.

  `opts`: `:many`, how many generated workflows to make besides the named ones (36 by default),
  and `:history`, the most older runs one workflow gets (all of its pattern by default; a workflow
  of Trust and budgets keeps all of its runs, the ones its level is earned by).

  ## The design's scale

  `scale: :design` makes the site look as the design's Overview board counts it: the samples above
  (with no generated ones unless `:many` says so), then `MishkaAutomation.Dev.DesignSamples` fills
  the site up to the board's numbers, 1,040 workflows and a day of about 8,500 runs, with `:days`
  days of runs written in bulk (7 by default). `clear/2` with `scale: :design` removes those too.
  """

  require Ash.Query

  alias Ash.Resource.Info
  alias AshPostgres.DataLayer.Info, as: DataLayerInfo
  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Dev.{DesignSamples, Generator, SampleWorkflows}

  alias MishkaAutomation.{
    BlockRule,
    Connection,
    ConnectionCall,
    KnowledgeMemory,
    KnowledgeNote,
    Project,
    ProjectMember,
    Provision,
    Removal,
    Run,
    Scope,
    Trigger,
    Version,
    Wait,
    Workflow
  }

  alias MishkaAutomation.Test.Engine
  alias MishkaAutomation.Tools.Stopped
  alias MishkaAutomation.Workflow.{States, Trust}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Dev.Seeds
  alias MishkaCmsCore.Install.Extensions

  @engine %{private: %{ash_oban?: true}}
  @moving [:held, :queued, :running]
  @tries 200
  @pause_ms 50
  @day 86_400
  @span 14 * @day

  # What the first run of a workflow of the design's scale was given: one that finds nothing to send.
  @first_input %{"item" => "1", "mode" => "hold"}

  # The note of the version `renew/2` publishes.
  @renewed "Its steps read what its start hands"

  @permissions [
    "admin:dashboard:automation:workflow",
    "admin:dashboard:automation:project",
    "admin:dashboard:automation:run",
    "admin:dashboard:automation:decision"
  ]

  @doc """
  Seeds the samples on `site_id` as `master` (a user of no site); answers the names of the
  workflows it made, `%{workflows: [name]}`, empty on a second run. It first sets Automation up on
  the site the way the installer does (`MishkaCmsCore.Install.Extensions.install/4`), so the site
  reads as installed: its permissions exist and what asks "has this site Automation?" (receipts)
  says yes.
  """
  @spec seed(String.t(), map(), keyword()) :: %{workflows: [String.t()]}
  def seed(site_id, master, opts \\ []) do
    {:ok, _report} = Extensions.install(site_id, Provision.manifest().app, %{}, master)
    # Loaded once: nearly every write below asks what its actor holds.
    master = AccessPermissions.with_permissions(master)

    people =
      Map.new(people(site_id), fn {key, user} ->
        {key, AccessPermissions.with_permissions(user)}
      end)

    projects = projects(site_id, master, people)
    people_states(site_id, master, projects, people)
    memory_on(site_id, master)
    connections(site_id, master)
    there = names(site_id)

    made =
      for spec <- SampleWorkflows.all(people, many(opts)),
          not MapSet.member?(there, spec.name),
          publishable?(spec, site_id, people) do
        spec
        |> cut(Keyword.get(opts, :history))
        |> make(projects[spec.project], site_id, master, people)

        spec.name
      end

    block_rules(site_id, master)
    models(site_id, master)
    connection_calls(site_id, master)
    signals(site_id, made)
    knowledge(site_id, master, projects)
    MishkaAutomation.Dev.EvalSamples.seed(site_id, master)
    MishkaAutomation.Dev.SpendSamples.seed(site_id, master)
    filled = design(opts[:scale], site_id, master, %{people: people, projects: projects}, opts)

    %{workflows: made ++ filled}
  end

  defp many(opts) do
    default = if opts[:scale] == :design, do: 0, else: 36
    Keyword.get(opts, :many, default)
  end

  defp design(:design, site_id, master, given, opts),
    do: DesignSamples.fill(site_id, master, given, opts)

  defp design(_small, _site_id, _master, _given, _opts), do: []

  @doc """
  Removes the sample workflows of `site_id`, the ones `seed/3` makes (by name, with the same
  `:many` and `:scale`), and with them their versions, runs, cards and journal, whose rows go
  with their workflow in the database; then the sample connections and blocklist rules. The
  site's people, projects and any other workflow stay.
  A seed after it makes them again, so a changed sample shows. Answers how many workflows went.
  """
  @spec clear(String.t(), keyword()) :: non_neg_integer()
  def clear(site_id, opts \\ []) do
    names = %{} |> SampleWorkflows.all(many(opts)) |> Enum.map(& &1.name)
    names = if opts[:scale] == :design, do: names ++ DesignSamples.names(), else: names
    repo = DataLayerInfo.repo(Workflow, :mutate)

    %{num_rows: removed} =
      repo.query!(
        "DELETE FROM mishka_automation_workflows WHERE site_id = $1 AND name = ANY($2)",
        [Ecto.UUID.dump!(site_id), names]
      )

    connections = Enum.map(SampleWorkflows.connections(), & &1.name)

    Connection
    |> Ash.Query.filter(name in ^connections)
    |> Ash.bulk_destroy!(:destroy, %{}, tenant: site_id, authorize?: false, strategy: :stream)

    patterns = Enum.map(SampleWorkflows.block_rules(), & &1.pattern)

    BlockRule
    |> Ash.Query.filter(pattern in ^patterns)
    |> Ash.bulk_destroy!(:destroy, %{}, tenant: site_id, authorize?: false, strategy: :stream)

    removed
  end

  @doc """
  Brings the samples `site_id` has already to what `seed/3` makes now, without the seed. Each sample
  workflow of `names` (all of them by default) whose steps read what its start does not hand gets the
  draft `MishkaAutomation.Dev.SampleWorkflows.renewed/2` answers, saved and published by its owner.

  One a person changed is not touched: its draft holds something that is not live, a version of it is
  not the seed's, its sentence is another, a setting of its Settings tab is not what a new workflow
  has, or it has another owner. One a person gave another name is no sample any more, and an archived
  one is not read. No run, card or version there is changed, and a second call finds nothing to do.
  Answers how many it `renewed`, and the names of those it `left` under why.

      MishkaAutomation.Dev.Samples.renew(site_id)
      MishkaAutomation.Dev.Samples.renew(site_id, ["Order confirmation"])
  """
  @spec renew(String.t(), [String.t()] | nil) :: %{
          renewed: non_neg_integer(),
          left: %{String.t() => [String.t()]}
        }
  def renew(site_id, names \\ nil) do
    specs = SampleWorkflows.all(%{}, many([]))
    inputs = Map.new(specs, &{&1.name, SampleWorkflows.first_input(&1)})
    notes = Enum.flat_map(specs, & &1.versions) ++ [@renewed]
    sentences = Map.merge(DesignSamples.sentences(), Map.new(specs, &{&1.name, &1.description}))
    samples = Map.keys(sentences)

    outcomes =
      for workflow <- named(site_id, for(name <- names || samples, name in samples, do: name)),
          input = Map.get(inputs, workflow.name, @first_input),
          draft = SampleWorkflows.renewed(workflow.draft, input),
          draft != workflow.draft,
          do:
            {workflow.name,
             changed_by_hand(workflow, notes, sentences) || renewed(workflow, draft)}

    {renewed, left} = Enum.split_with(outcomes, &match?({_name, :renewed}, &1))

    %{
      renewed: length(renewed),
      left: Enum.group_by(left, fn {_name, why} -> why end, fn {name, _why} -> name end)
    }
  end

  defp named(site_id, names) do
    Workflow
    |> Ash.Query.filter(name in ^names and state != :archived and not is_nil(owner_id))
    |> Ash.Query.sort(:name)
    |> Ash.Query.load([
      :owner,
      :live_version,
      versions: Ash.Query.select(Version, [:id, :note, :published_by_id])
    ])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  # What a person did to it, `nil` where the seed alone wrote it.
  defp changed_by_hand(workflow, notes, sentences) do
    cond do
      steps = steps_by_hand(workflow, notes) ->
        steps

      sentence(workflow.draft) != sentence_before(workflow, sentences) ->
        "its description was changed"

      settings_changed?(workflow) ->
        "its settings were changed"

      true ->
        nil
    end
  end

  # A person's save raises the stamp of a draft that was never published, and a person's publish has a
  # note of its own, or none.
  defp steps_by_hand(%{live_version: nil, draft_revision: 0}, _notes), do: nil
  defp steps_by_hand(%{live_version: nil}, _notes), do: "its draft was saved by a person"

  defp steps_by_hand(%{owner: owner, versions: versions} = workflow, notes) do
    cond do
      not Enum.all?(versions, &(&1.note in notes)) ->
        "a person published a version of it"

      Publishing.read(%{id: workflow.id, actor: owner}).changed? ->
        "its draft is not what is live"

      true ->
        nil
    end
  end

  # A new sentence holds at once, so it is neither a change of the draft nor of its stamp.
  defp sentence_before(%{live_version: nil, name: name}, sentences), do: sentences[name]
  defp sentence_before(%{live_version: live}, _sentences), do: sentence(live.definition)

  defp sentence(definition), do: get_in(definition, ["meta", "description"])

  # The seed makes a workflow with the settings of a new one, but the run mode, which is live at once,
  # and its owner publishes it.
  defp settings_changed?(workflow) do
    settings = Info.action(Workflow, :update_settings).accept -- [:name, :run_mode]

    workflow.run_mode != workflow.live_mode or
      Enum.any?(settings, &(Map.fetch!(workflow, &1) != Info.attribute(Workflow, &1).default)) or
      Enum.any?(workflow.versions, &(&1.published_by_id != workflow.owner_id))
  end

  # Saved and published together, or not at all.
  defp renewed(%{owner: owner, live_version: live, site_id: site_id} = workflow, draft) do
    opts = [actor: owner, tenant: site_id]

    saved =
      Ash.transact(Workflow, fn ->
        with {:ok, saved} <- MishkaAutomation.save_draft(workflow, draft, opts),
             do: published(saved, live, opts)
      end)

    case saved do
      {:ok, _renewed} -> :renewed
      {:error, error} -> "refused: " <> States.message(error)
    end
  end

  defp published(workflow, nil, _opts), do: {:ok, workflow}

  defp published(workflow, _live, opts),
    do: MishkaAutomation.publish_workflow(workflow, %{note: @renewed}, opts)

  defp cut(spec, nil), do: spec
  defp cut(%{trust: [_step | _steps]} = spec, _most), do: spec
  defp cut(spec, most), do: %{spec | history: Enum.take(spec.history, -most)}

  ## People and projects

  defp people(site_id) do
    roles =
      for key <- SampleWorkflows.people(),
          do: {SampleWorkflows.account(key), permissions(key)}

    site_id
    |> Seeds.seed_role_accounts(roles)
    |> Enum.zip(SampleWorkflows.people())
    |> Map.new(fn {user, key} -> {key, user} end)
  end

  @doc "The Automation areas every sample person holds, besides the site owner's all of Automation."
  @spec areas() :: [String.t()]
  def areas, do: @permissions

  # Alex Brandt is the site's owner: all of Automation, so Alex may raise levels.
  defp permissions(:alex), do: ["admin:dashboard:automation:*" | @permissions]
  defp permissions(_key), do: @permissions

  defp projects(site_id, master, people) do
    for {name, members} <- SampleWorkflows.projects(), into: %{} do
      project_id = project(name, site_id, master)
      joined = joined(project_id, site_id)

      for {key, role} <- members, not MapSet.member?(joined, people[key].id) do
        [project_id: project_id, user_id: people[key].id, role: role]
        |> by(master, site_id)
        |> Generator.project_member()
        |> Generator.generate()
      end

      {name, project_id}
    end
  end

  defp project(name, site_id, master) do
    case Project
         |> Ash.Query.filter(name == ^name)
         |> Ash.read_one!(tenant: site_id, authorize?: false) do
      %{id: id} ->
        id

      nil ->
        project =
          [name: name] |> by(master, site_id) |> Generator.project() |> Generator.generate()

        project.id
    end
  end

  defp joined(project_id, site_id) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project_id)
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> MapSet.new(& &1.user_id)
  end

  defp names(site_id) do
    Workflow
    |> Ash.Query.select([:name])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> MapSet.new(& &1.name)
  end

  # The call options of a write `actor` makes on the site `site_id`.
  defp by(input, actor, site_id), do: input ++ [actor: actor, tenant: site_id]

  ## People's states

  # Sara Nilsson's cards of Support are not sent to her ("May answer decision cards of this
  # project" off), and Nora Lindqvist, once an editor of Support, was removed from Automation: People
  # shows a role that answers no card and a person who lost access, their roles kept to give back.
  @quiet {"Support", :sara}
  @leaver {"nora.lindqvist", "Support", :editor}

  defp people_states(site_id, master, projects, people) do
    {project, key} = @quiet
    quiet(site_id, master, projects[project], people[key].id)
    leaver(site_id, master, projects)
  end

  defp quiet(site_id, master, project_id, user_id) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and user_id == ^user_id and may_answer == true)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.each(fn member ->
      member |> Generator.change_role(may_answer: false, actor: master) |> Generator.generate()
    end)
  end

  defp leaver(site_id, master, projects) do
    {account, project, role} = @leaver
    [user] = Seeds.seed_role_accounts(site_id, [{account, @permissions}])
    user_id = user.id

    case Removal
         |> Ash.Query.filter(user_id == ^user_id)
         |> Ash.exists?(tenant: site_id, authorize?: false) do
      true ->
        :ok

      false ->
        [project_id: projects[project], user_id: user_id, role: role]
        |> by(master, site_id)
        |> Generator.project_member()
        |> Generator.generate()

        [user_id: user_id, reason: "Moved to the shop team."]
        |> by(master, site_id)
        |> Generator.removal()
        |> Generator.generate()
    end
  end

  ## One workflow

  # A tool the site turned off or never allows holds the publish, and the site's choice stays.
  defp publishable?(%{versions: []}, _site_id, _people), do: true

  defp publishable?(spec, site_id, people),
    do: Stopped.of_workflow(spec.draft, site_id, nil, people[spec.owner]) == []

  defp make(spec, project_id, site_id, master, people) do
    owner = people[spec.owner]

    workflow =
      [
        name: spec.name,
        project_id: project_id,
        draft: spec.draft,
        level: spec.level,
        owner_id: owner.id
      ]
      |> by(master, site_id)
      |> Generator.workflow()
      |> Generator.generate()
      |> publish(spec, owner)

    if blocked?(spec), do: block_rules(site_id, master)

    who = %{
      master: master,
      owner: owner,
      people: people,
      site_id: site_id,
      by_hand?: spec.by_hand?
    }

    old = Enum.flat_map(spec.history, &act(&1, workflow, who))
    Enum.each(spec.now, &act(&1, workflow, who))
    _workflow = Enum.reduce(spec.after, workflow, &after_runs(&1, &2, who))
    backdate(workflow, old, site_id)

    spec.trust
    |> Enum.with_index()
    |> Enum.each(fn {step, index} ->
      trust(step, workflow.id, who, length(spec.trust) - index)
    end)
  end

  defp publish(workflow, %{versions: []}, _owner), do: workflow

  # Its owner saves and publishes each version. Each version but the live one carries its number
  # in its description, so no two versions are the same draft; the live one is the sample's own
  # draft.
  defp publish(workflow, %{versions: notes} = spec, author) do
    count = length(notes)

    notes
    |> Enum.reduce({workflow, 1}, fn note, {workflow, number} ->
      published =
        workflow
        |> save(spec, number, count, author)
        |> Generator.publish(note: note, actor: author)
        |> Generator.generate()

      {published, number + 1}
    end)
    |> elem(0)
  end

  defp save(workflow, _spec, 1, 1, _author), do: workflow

  defp save(workflow, spec, count, count, author),
    do: workflow |> Generator.save_draft(draft: spec.draft, actor: author) |> Generator.generate()

  defp save(workflow, spec, number, _count, author) do
    draft = put_in(spec.draft, ["meta", "description"], "#{spec.description} (v#{number})")
    workflow |> Generator.save_draft(draft: draft, actor: author) |> Generator.generate()
  end

  defp act({:run, input}, workflow, who), do: act({:run, input, []}, workflow, who)

  defp act({:run, input, answers}, workflow, who) do
    run = start(workflow, %{input: input}, who)
    _run = Enum.reduce(answers, run, &answer(&2, &1, who))
    [run.id]
  end

  defp act({:sandbox, input}, workflow, who) do
    run = start(workflow, %{input: input, sandbox: true}, who)
    [run.id]
  end

  defp act({:again, input}, workflow, who) do
    %{state: :failed} = failed = start(workflow, %{input: input}, who)

    run =
      [run_id: failed.id]
      |> by(who.owner, who.site_id)
      |> Generator.run_from()
      |> Generator.generate()
      |> settled(who.site_id)

    [failed.id, run.id]
  end

  defp after_runs({:lower, level, reason}, workflow, who) do
    workflow
    |> Generator.lower_level(level: level, reason: reason, actor: who.master)
    |> Generator.generate()
  end

  defp after_runs({:pause, reason}, workflow, who),
    do: workflow |> Generator.pause(reason: reason, actor: who.owner) |> Generator.generate()

  # An archive is a destroy that keeps the row, which `Ash.Generator` has no changeset for.
  defp after_runs({:archive, reason}, workflow, who) do
    {:ok, archived} = Scope.archive(workflow, %{reason: reason}, who.master)
    archived
  end

  ## Its level

  # What happens to a trust sample's level, each step through the actions as the person who does
  # it: its owner asks Alex (the site's owner), puts the gate's lines on record, Alex approves or
  # refuses, the master lowers it; `:expire` ends a raise as the engine's `:level_ended` trigger
  # does. Each entry it writes is then moved back `hours` hours, so the ledger reads as days
  # did, the newest last.
  defp trust({:ask, asker, lines}, id, who, hours) do
    card = ask(id, asker, lines, who)
    age_level(id, card, hours)
  end

  defp trust({:raise, asker, lines}, id, who, hours) do
    card = ask(id, asker, lines, who)
    approved = %{"answer" => "approved"}
    card |> Generator.answer(answer: approved, actor: who.people[:alex]) |> Generator.generate()
    age_level(id, card, hours)
  end

  defp trust({:refuse, asker, why}, id, who, hours) do
    card = ask(id, asker, [], who)
    refused = %{"answer" => "rejected", "note" => why, "reason_kind" => "other"}
    card |> Generator.answer(answer: refused, actor: who.people[:alex]) |> Generator.generate()
    age_level(id, card, hours)
  end

  defp trust({:lower, level, why}, id, who, hours) do
    id
    |> workflow(who)
    |> Generator.lower_level(level: level, reason: why, actor: who.people[:alex])
    |> Generator.generate()

    age_level(id, nil, hours)
  end

  defp trust(:expire, id, who, hours) do
    repo = DataLayerInfo.repo(Workflow, :mutate)

    repo.query!(
      "UPDATE mishka_automation_workflows SET level_until = now() AT TIME ZONE 'UTC' - interval '1 minute' WHERE id = $1",
      [Ecto.UUID.dump!(id)]
    )

    id |> workflow(who) |> Generator.drop_level() |> Generator.generate()

    age_level(id, nil, hours)
  end

  # The runs its next raise is earned by: they lie over a day more than the site's rule asks for, up to
  # now, and all that happened before them moves back by as long.
  defp trust({:runs, count}, id, who, _hours) do
    workflow = workflow(id, who)
    repo = DataLayerInfo.repo(Run, :mutate)
    seconds = (Trust.rule(who.site_id).spread_days + 1) * @day

    earlier(repo, workflow, seconds)
    ids = for _run <- 1..count//1, do: start(workflow, %{input: %{"item" => "0"}}, who).id
    spread(repo, ids, seconds)
  end

  defp ask(id, asker, lines, who) do
    person = who.people[asker]
    why = "It ran for weeks without a wrong action, and every card it asked was approved."

    workflow =
      id
      |> workflow(who)
      |> Generator.ask_level(to_id: who.people[:alex].id, reason: why, actor: person)
      |> Generator.generate()

    [card] =
      Wait
      |> Ash.Query.filter(workflow_id == ^workflow.id and purpose == :level and state == :open)
      |> Ash.read!(tenant: who.site_id, authorize?: false)

    Enum.reduce(lines, card, &record(&2, &1, person))
  end

  defp record(card, "expiry", person) do
    %{until_days: days} = SampleWorkflows.evidence_line("expiry")
    until = DateTime.add(DateTime.utc_now(), days, :day)

    card
    |> Generator.put_evidence(line: "expiry", until: until, actor: person)
    |> Generator.generate()
  end

  defp record(card, line, person) do
    given = line |> SampleWorkflows.evidence_line() |> Enum.to_list()

    card
    |> Generator.put_evidence([line: line, at: "today", by_id: person.id, actor: person] ++ given)
    |> Generator.generate()
  end

  defp workflow(id, who), do: Ash.get!(Workflow, id, tenant: who.site_id, authorize?: false)

  # The newest ledger entry of the workflow, and the request it answered, moved `hours` back.
  defp age_level(id, card, hours) do
    repo = DataLayerInfo.repo(Workflow, :mutate)
    seconds = hours * 3 * 3600 / 1

    repo.query!(
      """
      UPDATE mishka_automation_level_changes SET inserted_at = inserted_at - make_interval(secs => $2)
      WHERE id = (SELECT id FROM mishka_automation_level_changes WHERE workflow_id = $1
                  ORDER BY inserted_at DESC LIMIT 1) AND "from" IS NOT NULL
      """,
      [Ecto.UUID.dump!(id), seconds]
    )

    if card do
      repo.query!(
        "UPDATE mishka_automation_waits SET inserted_at = inserted_at - make_interval(secs => $2), answered_at = answered_at - make_interval(secs => $2) WHERE id = $1",
        [Ecto.UUID.dump!(card.id), seconds + 86_400]
      )
    end

    :ok
  end

  # A workflow that starts by itself is started by the master in the seed, one started by hand by
  # its owner, as a person on the site does.
  defp start(workflow, params, who) do
    starter = if who.by_hand?, do: who.owner, else: who.master

    [{:workflow_id, workflow.id} | Enum.to_list(params)]
    |> by(starter, who.site_id)
    |> started()
    |> settled(who.site_id)
  end

  @doc """
  The run made from `attrs` (`MishkaAutomation.Dev.Generator.run/1`), with what its card shows kept
  in its input: the `"card"` of `attrs`' input is no name a start asks for, so the run is made
  without it and holds it before its first step can run.
  """
  @spec started(keyword()) :: Run.t()
  def started(attrs) do
    {card, input} = Map.pop(attrs[:input] || %{}, "card")

    {:ok, run} =
      Ash.transact(Run, fn ->
        run = attrs |> Keyword.put(:input, input) |> Generator.run() |> Generator.generate()
        if card, do: keep_card(run, card)
        run
      end)

    run
  end

  defp keep_card(run, card) do
    DataLayerInfo.repo(Run, :mutate).query!(
      "UPDATE mishka_automation_runs SET input = COALESCE(input, '{}'::jsonb) || $2 WHERE id = $1",
      [Ecto.UUID.dump!(run.id), %{"card" => card}]
    )
  end

  defp answer(run, :stop, who) do
    run
    |> Generator.cancel(reason: SampleWorkflows.stop_reason(), actor: who.owner)
    |> Generator.generate()
    |> settled(who.site_id)
  end

  defp answer(run, {:answer, person, seconds, answer}, who) do
    age(run, seconds)

    run
    |> card(who)
    |> Generator.answer(answer: answer, actor: person(person, who))
    |> Generator.generate()

    settled(run, who.site_id)
  end

  defp answer(run, {:age, seconds}, _who) do
    age(run, seconds)
    run
  end

  defp answer(run, {:give, from, to, note}, who) do
    run
    |> card(who)
    |> Generator.give(to_id: who.people[to].id, note: note, actor: person(from, who))
    |> Generator.generate()

    run
  end

  defp answer(run, {:take_back, person}, who) do
    run |> card(who) |> Generator.take_back(actor: person(person, who)) |> Generator.generate()
    run
  end

  defp answer(run, {:remind, times}, who) do
    for _time <- 1..times//1 do
      run |> card(who) |> Generator.remind(context: %{now: noon()}) |> Generator.generate()
    end

    run
  end

  # Its time comes: the card is moved back past its end, then ended as the engine's `:expire`
  # trigger ends it; a running server of the same database may have ended it first.
  defp answer(run, :expire, who) do
    card = card(run, who)
    age(run, max(DateTime.diff(card.until, DateTime.utc_now()), 0) + 60)

    with %{state: :open} = open <- Ash.get!(Wait, card.id, tenant: who.site_id, authorize?: false) do
      open |> Generator.expire() |> Generator.generate()
    end

    settled(run, who.site_id)
  end

  defp answer(run, answer, who) do
    run
    |> card(who)
    |> Generator.answer(answer: answer, actor: who.owner)
    |> Generator.generate()

    settled(run, who.site_id)
  end

  defp card(run, who) do
    [card] =
      Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open and kind == :decision)
      |> Ash.read!(tenant: who.site_id, authorize?: false)

    card
  end

  defp person(:owner, who), do: who.owner
  defp person(key, who), do: Map.fetch!(who.people, key)

  # A run and its open card are moved back by `seconds`, so the card has waited that long.
  defp age(run, seconds) do
    repo = DataLayerInfo.repo(Run, :mutate)
    move(repo, run.id, seconds)
  end

  # A reminder is sent at noon of today, outside any quiet hours.
  defp noon, do: %{DateTime.utc_now() | hour: 12, minute: 0, second: 0, microsecond: {0, 6}}

  @doc """
  Runs the engine's queued jobs and reads `run` again until it stops moving (or after about ten
  seconds), since a job another node of the same database took is waited for; a step the level
  gate holds is approved by the workflow's owner on the way. Answers the run as it is then.
  """
  @spec settled(Run.t(), String.t(), non_neg_integer()) :: Run.t()
  def settled(run, site_id, tries \\ @tries) do
    :ok = Engine.drain()
    now = Ash.get!(Run, run.id, tenant: site_id, authorize?: false)

    case now.state do
      state when state in @moving and tries > 0 ->
        Process.sleep(@pause_ms)
        settled(now, site_id, tries - 1)

      :waiting ->
        let_through(now, site_id, tries)

      _settled ->
        now
    end
  end

  # A step the level gate holds (`MishkaAutomation.Trust.Gate`: an outside or permanent step at
  # level 1 or 2, any step of a risk class) is let through by the workflow's owner, so a sample
  # runs as its pattern says; a card of a step that asks a person stays open for the seed to
  # answer as the sample says.
  defp let_through(run, site_id, tries) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open and purpose == :level_gate)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> case do
      [] ->
        run

      cards ->
        %{workflow: %{owner: owner}} = Ash.load!(run, [workflow: :owner], authorize?: false)

        for card <- cards do
          card
          |> Generator.answer(answer: %{"answer" => "approved"}, actor: owner)
          |> Generator.generate()
        end

        settled(run, site_id, tries)
    end
  end

  ## Connections

  # Each sample connection is saved by the master through the site's action twin, unless one of its
  # name is there. Then its state is set as the engine and a person would: paused through
  # `:update`, a last use or a refusal through the engine's `:used`; only the times are moved back
  # (the last use, the refusal, the end date), as the runs' dates are. They are saved last first, so
  # the list, newest first, reads them in their order.
  defp connections(site_id, master) do
    there =
      Connection
      |> Ash.Query.select([:name])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> MapSet.new(&to_string(&1.name))

    for spec <- Enum.reverse(SampleWorkflows.connections()),
        not MapSet.member?(there, spec.name) do
      [
        name: spec.name,
        description: spec.description,
        kind: spec.kind,
        options: spec.options,
        base_url: spec.base_url,
        secret: spec.secret,
        ends_in: ends_in(spec.state)
      ]
      |> by(master, site_id)
      |> Generator.connection()
      |> Generator.generate()
      |> state(spec.state, master)
      |> dated(spec.state)
    end

    :ok
  end

  @jobs [
    {"default", "claude-opus-5-5", "claude-sonnet-5-5", :medium},
    {"fast_cheap", "claude-haiku-5-5", "claude-sonnet-5-5", :low},
    {"writing", "claude-sonnet-5-5", "claude-haiku-5-5", :medium},
    {"hardest", "claude-fable-5-2", "claude-opus-5-5", :high},
    {"judge", "claude-opus-5-5", nil, :medium}
  ]

  # The site's Anthropic provider, its key, its models and its jobs (see the moduledoc), made by
  # the master through the rows' own actions.
  defp models(site_id, master) do
    there? =
      MishkaAutomation.ModelProvider
      |> Ash.Query.filter(kind == "anthropic")
      |> Ash.exists?(tenant: site_id, authorize?: false)

    if not there?, do: anthropic(site_id, master)
    :ok
  end

  defp anthropic(site_id, master) do
    provider =
      [kind: "anthropic"]
      |> by(master, site_id)
      |> Generator.model_provider()
      |> Generator.generate()

    key =
      Connection
      |> Ash.Query.filter(name == "Anthropic key")
      |> Ash.read_one!(tenant: site_id, authorize?: false)

    if key do
      [provider_id: provider.id, connection_id: key.id]
      |> by(master, site_id)
      |> Generator.model_provider_key()
      |> Generator.generate()
    end

    models =
      for id <- ~w(claude-opus-5-5 claude-sonnet-5-5 claude-haiku-5-5 claude-fable-5-2),
          into: %{} do
        model =
          [provider_id: provider.id, model_id: id]
          |> by(master, site_id)
          |> Generator.model()
          |> Generator.generate()
          |> Generator.conformed()

        {id, model}
      end

    for {job, model, fallback, effort} <- @jobs do
      [
        job: job,
        model_id: models[model].id,
        fallback_id: fallback && models[fallback].id,
        effort: effort
      ]
      |> by(master, site_id)
      |> Generator.model_job()
      |> Generator.generate()
    end
  end

  defp ends_in({:ends, _days, _seconds}), do: "30"
  defp ends_in(_state), do: "never"

  defp state(connection, {:paused, _seconds}, master) do
    used(connection, false)

    connection
    |> Generator.change_connection(paused: true, actor: master)
    |> Generator.generate()
  end

  defp state(connection, {:refused, _seconds}, _master) do
    used(connection, false)
    used(connection, true)
  end

  defp state(connection, :new, _master), do: connection
  defp state(connection, _state, _master), do: used(connection, false)

  defp used(connection, refused),
    do: connection |> Generator.used(refused: refused) |> Generator.generate()

  # The times are counted back from the server's clock in UTC and sent as plain UTC times, as the
  # columns keep them: the database's `now()` is in its own time zone, and a column without one
  # would take its local hour.
  defp dated(_connection, :new), do: :ok

  defp dated(connection, state) do
    repo = DataLayerInfo.repo(Connection, :mutate)
    id = Ecto.UUID.dump!(connection.id)

    {set, values} =
      case state do
        {:used, seconds} ->
          {"last_used_at = $2, taken_at = $2", [ago(seconds)]}

        {:paused, seconds} ->
          {"last_used_at = $2, paused_at = $2", [ago(seconds)]}

        {:refused, seconds} ->
          {"last_used_at = $2, refused_at = $2", [ago(seconds)]}

        {:ends, days, seconds} ->
          {"last_used_at = $2, taken_at = $2, ends_at = $3",
           [ago(seconds), ago(-days * 86_400 - 3600)]}
      end

    repo.query!("UPDATE mishka_automation_connections SET #{set} WHERE id = $1", [id | values])
  end

  defp ago(seconds), do: NaiveDateTime.add(NaiveDateTime.utc_now(), -seconds, :second)

  # The calls of the sample connections, kept as the HTTP step keeps them (`:record`, sorted as
  # `MishkaAutomation.Connection.Calls.record/4` sorts a call), with the workflow and step that
  # would make them, then moved back over the last day; one test of GitHub by the master, as Test it keeps it. A
  # connection that already has calls gets none, so a second seed adds nothing.
  defp connection_calls(site_id, master) do
    connections =
      Connection
      |> Ash.Query.load(:calls)
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> Map.new(&{to_string(&1.name), &1})

    workflows =
      Workflow
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> Map.new(&{&1.name, &1.id})

    for {name, workflow, step_id, method, path, calls} <- SampleWorkflows.connection_calls(),
        connection = connections[name],
        connection && connection.calls == [] do
      for {_minutes, status, ms} <- calls do
        {outcome, message} = outcome(status)

        [
          connection_id: connection.id,
          workflow_id: workflows[workflow],
          step_id: step_id,
          method: method,
          path: URI.parse((connection.base_url || "") <> path).path || "/",
          status: status,
          outcome: outcome,
          ms: ms,
          message: message,
          tenant: connection.site_id,
          context: @engine
        ]
        |> Generator.connection_call()
        |> Generator.generate()
      end

      if name == "GitHub · mishka-group", do: tested(connection, master)
      called_at(connection, [{40, nil, nil} | calls])
    end

    :ok
  end

  # What the service answered, as the HTTP step sorts it: no answer is a timeout, a 401 or 403 a
  # refusal, a 422 a failed call.
  defp outcome(nil), do: {:failed, "timeout"}
  defp outcome(status) when status in [401, 403], do: {:refused, nil}
  defp outcome(422), do: {:failed, "HTTP 422"}
  defp outcome(_status), do: {:answered, nil}

  defp tested(connection, master) do
    [
      connection_id: connection.id,
      by_id: master.id,
      source: :test,
      ms: 212,
      tenant: connection.site_id,
      context: @engine
    ]
    |> Generator.connection_call()
    |> Generator.generate()
  end

  # The calls were kept just now, the test last: each is moved back by its own minutes, the
  # test by 40, counted as `dated/2` counts.
  defp called_at(connection, calls) do
    repo = DataLayerInfo.repo(ConnectionCall, :mutate)

    ids =
      ConnectionCall
      |> Ash.Query.filter(connection_id == ^connection.id)
      |> Ash.Query.sort(source: :desc, at: :asc, id: :asc)
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: connection.site_id, authorize?: false, page: false)

    for {%{id: id}, {minutes, _status, _ms}} <- Enum.zip(ids, calls) do
      repo.query!(
        "UPDATE mishka_automation_connection_calls SET at = $2 WHERE id = $1",
        [Ecto.UUID.dump!(id), ago(minutes * 60)]
      )
    end
  end

  ## The blocklist

  # Whether a step of `spec` is one the sample rules never allow: its runs come after them.
  defp blocked?(%{draft: %{"steps" => steps}}) do
    Enum.any?(SampleWorkflows.block_rules(), fn %{pattern: pattern} ->
      Enum.any?(steps, &BlockRule.blocks_step?(pattern, &1))
    end)
  end

  # The site's sample rules (`SampleWorkflows.block_rules/0`), each added by the master unless one
  # of its pattern is there.
  defp block_rules(site_id, master) do
    there =
      BlockRule
      |> Ash.Query.select([:pattern])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> MapSet.new(& &1.pattern)

    for rule <- SampleWorkflows.block_rules(), not MapSet.member?(there, rule.pattern) do
      [pattern: rule.pattern, why: rule.why]
      |> by(master, site_id)
      |> Generator.block_rule()
      |> Generator.generate()
    end

    :ok
  end

  ## Memory runs

  # A memory version is published only on a site a master named in `Memory.sites_key/0`, so the
  # master adds the site before any workflow is made; the sites already named stay.
  ## Knowledge

  # The notes Knowledge shows (#233): the Site memory's and Content's, the three pricing tables a
  # trail of replaced notes, each older one marked old. A note already there by its title is left.
  @site_notes [
    {"Pricing table, launch",
     "Starter is free for one site. Team is $19 a month for up to five sites. Agency is $79 a month with no limit on sites.",
     ["pricing"], nil, "Prices changed"},
    {"Pricing table, October",
     "Starter stays free for one site. Team is $24 a month for up to five sites. Agency is $89 a month with no limit on sites, and a year paid at once gets two months free.",
     ["pricing"], "Pricing table, launch", "Replaced by a newer note"},
    {"Pricing table, November",
     "Starter stays free for one site. Team is $24 a month for up to ten sites. Agency is $89 a month with no limit on sites. A year paid at once gets two months free.",
     ["pricing"], "Pricing table, October", nil},
    {"Multi-site: one install, many domains",
     "One install serves many sites. Each site has its own domain, its own admins and its own content. A search is filtered by site before it ranks anything, so one site never reads another's notes.",
     ["cms", "tenancy"], nil, nil},
    {"Rules for comments",
     "A comment with a link from a new account waits for a person. A comment that names a price or a refund is answered from the pricing note. Insults are hidden at once and the author is told why.",
     ["moderation", "comments"], nil, nil}
  ]
  @content_notes [
    {"Reviewer said: cite the changelog",
     "A post about a release names the changelog entry it comes from, with its version. A draft without it goes back to the writer.",
     ["writing", "release"], :lesson},
    {"House style for posts",
     "Short sentences. One idea a paragraph. A heading is a full sentence. Numbers are written as digits, and a product name is linked to its page once.",
     ["writing", "style"], :article},
    {"Voice note from the editor, written out",
     "We publish the release post on the day of the release, before noon. The teaser for social goes out an hour later.",
     ["release", "schedule"], :chat}
  ]

  defp knowledge(site_id, master, projects) do
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site_id)

    memories =
      KnowledgeMemory
      |> Ash.Query.filter(origin in [:site, :project])
      |> Ash.read!(tenant: site_id, authorize?: false)

    there =
      KnowledgeNote
      |> Ash.Query.select([:id, :title])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.title, &1})

    site_memory = Enum.find(memories, &(&1.origin == :site))
    content = Enum.find(memories, &(&1.project_id == projects["Content"]))

    kept =
      Enum.reduce(@site_notes, there, fn {title, text, tags, replaces, old}, kept ->
        Map.put_new_lazy(kept, title, fn ->
          [
            memory_id: site_memory.id,
            title: title,
            text: text,
            tags: tags,
            summary: text,
            replaces_id: kept[replaces] && kept[replaces].id
          ]
          |> by(master, site_id)
          |> Generator.knowledge_note()
          |> Generator.generate()
          |> made_old(old, master)
        end)
      end)

    for {title, text, tags, kind} <- @content_notes, content, not Map.has_key?(kept, title) do
      [
        memory_id: content.id,
        title: title,
        text: text,
        tags: tags,
        kind: kind,
        summary: text,
        scope: :project,
        project_id: content.project_id
      ]
      |> by(master, site_id)
      |> Generator.knowledge_note()
      |> Generator.generate()
    end

    :ok
  end

  defp made_old(note, nil, _master), do: note

  defp made_old(note, why, master),
    do:
      note
      |> Generator.knowledge_note_life(:make_old, why: why, actor: master)
      |> Generator.generate()

  defp memory_on(site_id, master) do
    named = List.wrap(MishkaCmsCore.Settings.get(MishkaAutomation.Memory.sites_key(), []))

    case site_id in named do
      true ->
        :ok

      false ->
        {:ok, _saved} =
          MishkaAutomation.Settings.Store.put(master, nil, MishkaAutomation.Memory.sites_key(), [
            site_id | named
          ])

        :ok
    end
  end

  ## Signals

  # Each workflow made in this seed that starts on a webhook, a CMS event or a signal hears one,
  # through the trigger's own `:fire` (the engine's), so the Triggers part's log reads every kind.
  # A schedule's signals come from the engine's scheduler, and a second seed fires nothing.
  # The runs they start are left settled, so what comes after reads each workflow's state.
  defp signals(site_id, made) do
    triggers =
      Trigger
      |> Ash.Query.filter(
        type in ["webhook", "event", "signal"] and is_nil(removed_at) and workflow.name in ^made and
          workflow.live_mode != :memory
      )
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)

    triggers
    |> Enum.with_index()
    |> Enum.each(fn {trigger, index} ->
      given = SampleWorkflows.signal(trigger.type, trigger.settings, index)

      {:ok, _signal} =
        MishkaAutomation.fire_trigger(trigger, given,
          tenant: site_id,
          context: %{private: %{ash_oban?: true}}
        )
    end)

    :ok = Engine.drain()

    Run
    |> Ash.Query.filter(state in ^@moving and workflow.name in ^made)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.each(&settled(&1, site_id))
  end

  ## The dates

  @doc """
  Moves the runs `run_ids` (oldest first) of `workflow` back over the last fourteen days, the
  oldest the furthest, each with its step runs, cards, branches and journal, and the workflow's
  versions back before them, the live one fifteen days and each older one nine more, and the entry
  of its level history that says it was made, before its first version.
  """
  @spec backdate(Workflow.t(), [String.t()], String.t()) :: :ok
  def backdate(workflow, run_ids, site_id) do
    repo = DataLayerInfo.repo(Run, :mutate)
    spread(repo, run_ids, @span)
    versions(repo, workflow, site_id)
  end

  # Moves the runs `run_ids` (oldest first) back over the last `span` seconds.
  defp spread(repo, run_ids, span) do
    count = length(run_ids)

    run_ids
    |> Enum.with_index()
    |> Enum.each(fn {id, index} ->
      seconds = div((count - index) * span, max(count, 1)) - rem(index * 7919, 3600)
      move(repo, id, max(seconds, 3600))
    end)
  end

  # The rows of a workflow itself, each with the times it holds; a run's own cards move with their run.
  @behind [
    {"mishka_automation_versions", ~w(published_at), ""},
    {"mishka_automation_level_changes", ~w(inserted_at), ""},
    {"mishka_automation_waits", ~w(inserted_at answered_at), " AND run_id IS NULL"}
  ]

  # What `workflow` has behind it, moved `seconds` further back: its runs, its versions, its level
  # history and the requests of it.
  defp earlier(repo, workflow, seconds) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: workflow.site_id, authorize?: false, page: false)
    |> Enum.each(&move(repo, &1.id, seconds))

    for {table, columns, only} <- @behind do
      set = Enum.map_join(columns, ", ", &"#{&1} = #{&1} - make_interval(secs => $2)")

      repo.query!("UPDATE #{table} SET #{set} WHERE workflow_id = $1#{only}", [
        Ecto.UUID.dump!(workflow.id),
        seconds / 1
      ])
    end
  end

  @moves [
    {"mishka_automation_runs", "id",
     ~w(inserted_at updated_at finished_at deadline_at pieces_forgotten_at)},
    {"mishka_automation_step_runs", "run_id", ~w(inserted_at finished_at closed_at deadline_at)},
    {"mishka_automation_waits", "run_id", ~w(inserted_at answered_at until given_at remind_at)},
    {"mishka_automation_branches", "run_id", ~w(inserted_at started_at finished_at deadline_at)},
    {"mishka_automation_run_events", "run_id", ~w(at)}
  ]

  defp move(repo, run_id, seconds) do
    for {table, key, columns} <- @moves do
      set = Enum.map_join(columns, ", ", &"#{&1} = #{&1} - make_interval(secs => $2)")

      repo.query!("UPDATE #{table} SET #{set} WHERE #{key} = $1", [
        Ecto.UUID.dump!(run_id),
        seconds / 1
      ])
    end

    run_id
    |> open_waits()
    |> Enum.each(&wake_at/1)
  end

  defp open_waits(run_id) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(run_id == ^run_id and state == :open and not is_nil(until))
    |> Ash.read!(page: false)
  end

  defp wake_at(wait) do
    AshOban.run_trigger(wait, :expire,
      scheduled_at: wait.until,
      unique: [period: :infinity, states: [:scheduled], keys: [:primary_key]],
      replace: [scheduled: [:scheduled_at]]
    )
  end

  defp versions(repo, workflow, site_id) do
    versions =
      Version
      |> Ash.Query.filter(workflow_id == ^workflow.id)
      |> Ash.Query.sort(number: :desc)
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)

    versions
    |> Enum.with_index()
    |> Enum.each(fn {version, index} ->
      repo.query!(
        "UPDATE mishka_automation_versions SET published_at = published_at - make_interval(secs => $2) WHERE id = $1",
        [Ecto.UUID.dump!(version.id), (15 + index * 9) * @day / 1]
      )
    end)

    repo.query!(
      ~s|UPDATE mishka_automation_level_changes SET inserted_at = inserted_at - make_interval(secs => $2) WHERE workflow_id = $1 AND "from" IS NULL|,
      [Ecto.UUID.dump!(workflow.id), (16 + length(versions) * 9) * @day / 1]
    )
  end
end
