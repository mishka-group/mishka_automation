# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Live do
  @moduledoc """
  The latest run drawn over the workflow builder's canvas (#33, "Something running"; #76): a dot
  on each step (green done, indigo running, amber waiting for a person, red failed, grey not
  reached) and the run log line.

  The builder follows the topics `topics/1` names, the runs of the workflow's site as
  `MishkaAutomation.Run` broadcasts them, and hands each message to `overlay/3`
  (`MishkaCmsCore.Builder.Kind.Document`, through `MishkaAutomationWeb.Builder.Document`): a run of
  this workflow that moved is read again with its step runs (two reads; the step runs without
  their input and output, which the run panel reads for its chosen step only), and the overlay is
  `%{run: %{id, state, step, step_name, ...}, steps: %{step_id => state}, ran, held}`, the run's
  own start's trigger (its `start_key`) done once it started. `ran` is each step's newest step
  run (`%{id, state, time}`), `held` what a sandbox run kept from doing (`%{effects, people, models}`,
  `nil` for a real run). A run of another workflow is ignored. `{:automation_level, level}`, sent
  by the Level drawer once it lowered the workflow, keeps the new level as the overlay's `level`,
  which the Level chip reads before the session's (`level/1`). The first message, `:opened`,
  reads the workflow's level now and the newest run. A run that starts or ends
  answers `{:ok, overlay, :audit}`, so the Audit's "Never tried in the sandbox" and its runs card follow
  it without a reload.

  The toolbar's "Hide the latest run" flips the overlay's `shown?` (the builder's
  `:toggle_overlay`); `toggle_label/1` is its words. The run log line at the foot of the canvas
  (`MishkaAutomationWeb.Builder.RunLog`) says what the latest run is doing, with `line/1`.

  `called` names the workflows that "Run another workflow" steps run, for their cards: read as the
  editor opens, and again on `:automation_called`, which the Step tab sends when such a step names
  another one.

  ## The Preview's run

  The builder's Preview (`MishkaAutomationWeb.Builder.Preview`) follows one run's topics as well:
  a step run of the run drawn (`automation:step_run:<run_id>`) reads it again, so a step's dot
  turns running as it starts. Every drawn run also carries what the Preview bar shows:

    * `:line`: "Sandbox run #12 · running "Fetch"", then the end sentence ("It finished well in
      4 s", "It failed at "Fetch": …", "It was stopped");
    * `:link`: `{"Open the run", path}`;
    * `:walked`: `%{edge_id => true}` for the pipes the run went along, a pipe whose two groups
      both ran a step, for a run that keeps the draft it ran (the canvas draws the others dulled);
      `nil` for a run pinned to a version, so no pipe is dulled.

  A sandbox run the reader started that fails chooses its failed step on the canvas once, so the
  rail opens on it with its log.

  ## The tables of the History sheet

  The builder hands this module every message its page hears that the builder does not know. A
  broadcast that one of the sheet's Gervaz tables follows (`MishkaAutomation.WorkflowDraft`'s, a
  `MishkaAutomation.Version` published, a workflow whose live version moved) goes on to that table
  (`MishkaGervaz.Table.Realtime.forward/1`), so a second tab sees a named draft saved, a version
  published or a roll back in the first without a reload. The page is the builder's, whose kind
  host hands it here, so this is gervaz's forwarder for a page that keeps its own `handle_info/2`.

  ## A rail tab that listens

  The Assistant tab names itself once with `{:automation_listens, {module, id}}`, kept as the
  overlay's `listens`. Each message of the talk with the assistant (`MishkaAutomation.AssistantMessage`)
  and of its run's turns (`MishkaAutomation.AgentTurn`, `{:agent_text, …}`) then goes to that
  component as `heard:`, and the page itself draws nothing for it.
  """
  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, AssistantMessage, Run, StepRun, Workflow}
  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Engine.{Errors, Needs, Sandbox}
  alias MishkaAutomation.Workflow.{Called, Definition, Draft}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Run.{Page, Words}
  alias MishkaCmsBuilder.{DocumentSession, Graph}

  @ended [:succeeded, :failed, :cancelled, :skipped]
  @step_run_fields [
    :id,
    :step_id,
    :type,
    :state,
    :outcome,
    :recorded,
    :run_ms,
    :inserted_at,
    :finished_at
  ]

  @doc "The run topics of the editor's site: every site's for a master."
  @spec topics(map()) :: [String.t()]
  def topics(%{site_id: site_id}), do: MishkaAutomation.Topics.runs(site_id)

  @doc "The overlay after `message`, or `:ignore`."
  @spec overlay(term(), map(), map()) :: {:ok, map()} | :ignore
  def overlay(:opened, overlay, %{id: id, actor: actor} = ctx) do
    {site_id, level} = stands_at(actor, id)
    overlay = overlay |> Map.merge(of_document(ctx)) |> Map.put(:level, level)

    Run
    |> Ash.Query.filter(workflow_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read(actor: actor, tenant: site_id)
    |> case do
      {:ok, [run]} -> {:ok, drawn(overlay, run, actor)}
      _none -> {:ok, Map.merge(overlay, %{run: nil, steps: %{}})}
    end
    |> then(fn {:ok, overlay} -> {:ok, Map.put(overlay, :wish?, wish?(actor, id, site_id))} end)
  end

  def overlay(
        %Phoenix.Socket.Broadcast{payload: %{data: %Run{workflow_id: id} = run}},
        overlay,
        %{id: id, actor: actor} = ctx
      ) do
    next = overlay |> drawn(run, actor) |> chose_failed(run, ctx)
    audited(next, overlay, run)
  end

  def overlay(
        %Phoenix.Socket.Broadcast{payload: %{data: %StepRun{run_id: run_id} = step_run}},
        %{run: %{id: run_id}} = overlay,
        %{actor: actor} = ctx
      ) do
    case Ash.get(Run, run_id, actor: actor, tenant: step_run.site_id) do
      {:ok, run} -> {:ok, overlay |> drawn(run, actor) |> chose_failed(run, ctx)}
      {:error, _gone} -> :ignore
    end
  end

  def overlay({:automation_level, level}, overlay, _ctx) when level in 1..4,
    do: {:ok, Map.put(overlay, :level, level)}

  # A "Run another workflow" step names another one: the cards say it by name.
  def overlay(:automation_called, overlay, ctx),
    do: {:ok, Map.merge(overlay, of_document(ctx))}

  # A rail tab drawn in this page that follows more than the page draws names itself once.
  def overlay({:automation_listens, {module, id}}, overlay, _ctx) when is_atom(module),
    do: {:ok, Map.put(overlay, :listens, {module, id})}

  def overlay(message, overlay, _ctx) do
    listened(message, overlay[:listens])
    MishkaGervaz.Table.Realtime.forward(message)
    :ignore
  end

  # What the cards of the steps say of the whole document: the names of the workflows they run, one
  # query and only when a step runs one, and the people the workflow names to answer its cards.
  defp of_document(%{token: token} = ctx) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{document: document}} ->
        %{called: called(document, ctx), answerers: Document.answerers(document)}

      :error ->
        %{called: %{}, answerers: []}
    end
  end

  defp of_document(_no_session), do: %{called: %{}, answerers: []}

  defp called(document, %{actor: actor} = ctx) do
    document.nodes
    |> Enum.map(&Called.of_node/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Called.names(Document.site_of(ctx), actor)
  end

  # The talk with the assistant and the turns of its run, for the tab that asked. A tab that is
  # closed is not there to hear one, and the message ends here.
  defp listened(%Phoenix.Socket.Broadcast{payload: %{data: %resource{}}} = message, {module, id})
       when resource in [AssistantMessage, AgentTurn],
       do: Phoenix.LiveView.send_update(module, id: id, heard: message)

  defp listened({:agent_text, _text} = message, {module, id}),
    do: Phoenix.LiveView.send_update(module, id: id, heard: message)

  defp listened(_message, _listener), do: :ok

  # A run that starts or ends changes what the Audit reads from runs ("Never tried in the
  # sandbox", the last runs' card), so the builder works it out again: once when a run is first
  # drawn, once when it ends.
  defp audited(next, %{run: %{id: id, state: state}}, %Run{id: id, state: state}), do: {:ok, next}

  defp audited(next, %{run: %{id: id}}, %Run{id: id, state: state}) when state in @ended,
    do: {:ok, next, :audit}

  defp audited(next, %{run: %{id: id}}, %Run{id: id}), do: {:ok, next}

  defp audited(next, _overlay, _new_run), do: {:ok, next, :audit}

  # A message may wait for the assistant: the sentence a workflow was started with, or what a person
  # asked on the card of a changed answer. The page then opens on the Assistant tab, which sends it. One
  # query by the talk's index.
  defp wish?(actor, id, site_id),
    do: is_binary(site_id) and AssistantMessage.waiting?(id, site_id, actor.id)

  # The site of the workflow, whose runs a master reads too, and its level now: the session outlives
  # its page, so the level it was opened at may be an old one.
  defp stands_at(actor, id) do
    case Ash.get(Workflow, id, action: :read_any, authorize?: false) do
      {:ok, workflow} -> {workflow.site_id, workflow.level}
      _gone -> {actor.site_id, nil}
    end
  end

  defp drawn(overlay, run, actor) do
    step_runs =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.Query.select(@step_run_fields)
      |> Ash.read!(actor: actor, tenant: run.site_id)

    steps =
      step_runs
      |> Map.new(&{&1.step_id, stands(&1, run)})
      |> Map.put(run.start_key || MishkaAutomationWeb.Builder.TriggerPart.main_id(), :done)

    drawn_run = %{
      id: run.id,
      number: run.number,
      sandbox: run.sandbox,
      started_by_id: run.started_by_id,
      state: run.state,
      warned: run.warned,
      step: run.current_step_id,
      step_name: step_name(run, actor),
      waits_for: waits_for(run, step_runs),
      error: Errors.readable(run.error),
      seconds: seconds(run),
      version_id: run.version_id,
      started_at: run.inserted_at
    }

    Map.merge(overlay, %{
      run: drawn_run,
      steps: steps,
      ran: ran(step_runs),
      held: held(run, step_runs),
      line: line(drawn_run),
      link: {gettext("Open the run"), MishkaAutomationWeb.Routes.run_path(run.id)},
      walked: walked(run, steps)
    })
  end

  # The newest step run of each step: the run panel's time beside the step and the step run whose
  # details it reads when the step is chosen, with the `ids` of all its step runs, whose lines are
  # its log (a step that waited goes on in a new one).
  defp ran(step_runs) do
    ids = Enum.group_by(step_runs, & &1.step_id, & &1.id)

    Map.new(step_runs, fn step_run ->
      {step_run.step_id,
       %{
         id: step_run.id,
         ids: ids[step_run.step_id],
         state: step_run.state,
         time: Page.took(step_run)
       }}
    end)
  end

  # What a sandbox run kept from doing (`MishkaAutomation.Engine.Sandbox`): the steps it only wrote
  # down because they change something, and those that would ask a person, which it answered; and how
  # many steps set to run for real asked their model.
  defp held(%{sandbox: true}, step_runs) do
    recorded = Enum.filter(step_runs, & &1.recorded)
    people = Enum.count(recorded, &(kind(&1.type) == :human))

    models =
      for step_run <- step_runs,
          Sandbox.reached(step_run) == :model,
          into: MapSet.new(),
          do: step_run.step_id

    %{
      effects: length(recorded) - people,
      people: people,
      models: MapSet.size(models)
    }
  end

  defp held(_run, _step_runs), do: nil

  defp kind(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind
      :error -> nil
    end
  end

  defp seconds(%{finished_at: %DateTime{} = finished, inserted_at: %DateTime{} = started}),
    do: max(DateTime.diff(finished, started), 0)

  defp seconds(_run), do: nil

  defp walked(%{definition: %{} = stored}, steps) do
    case Definition.builder(stored) do
      {:ok, definition} ->
        graph = definition |> Draft.of() |> Document.to_graph()

        ran =
          for node <- graph.nodes,
              Map.get(steps, node.id) in [:done, :running, :waiting, :failed],
              into: MapSet.new(),
              do: node.container

        for edge <- graph.edges,
            MapSet.member?(ran, edge.from) and MapSet.member?(ran, edge.to),
            into: %{},
            do: {edge.id, true}

      {:error, _errors} ->
        nil
    end
  end

  defp walked(_run, _steps), do: nil

  defp chose_failed(
         %{run: %{state: :failed, sandbox: true, step: step, id: id}} = overlay,
         %{started_by_id: by},
         %{actor: %{id: by}, token: token}
       )
       when is_binary(step) and is_binary(token) do
    case overlay[:chosen] do
      ^id ->
        overlay

      _not_yet ->
        DocumentSession.select(token, {:node, step}, :canvas)
        Map.put(overlay, :chosen, id)
    end
  end

  defp chose_failed(overlay, _run, _ctx), do: overlay

  @doc """
  The Preview bar's line for a drawn run (`overlay.run`): what it is doing now, then how it ended.
  """
  @spec line(map() | nil) :: String.t() | nil
  def line(nil), do: nil

  def line(%{state: :succeeded, warned: true, seconds: seconds}) when is_integer(seconds),
    do: gettext("It finished with a warning in {$n} s", n: seconds)

  def line(%{state: :succeeded, warned: true}), do: gettext("It finished with a warning")

  def line(%{state: :succeeded, seconds: seconds}) when is_integer(seconds),
    do: gettext("It finished well in {$n} s", n: seconds)

  def line(%{state: :succeeded}), do: gettext("It finished well")

  def line(%{state: :failed, step_name: step, error: error}) when is_binary(error),
    do: gettext("It failed at \"{$step}\": {$error}", step: step, error: error)

  def line(%{state: :failed, step_name: step}),
    do: gettext("It failed at \"{$step}\"", step: step)

  def line(%{state: :cancelled}), do: gettext("It was stopped")
  def line(%{state: :skipped, error: error}) when is_binary(error), do: error

  def line(%{state: :waiting, waits_for: :person, step_name: step} = run),
    do: gettext("{$run} · waits for an answer at \"{$step}\"", run: run_name(run), step: step)

  def line(%{state: :waiting, waits_for: :budget, step_name: step} = run),
    do: gettext("{$run} · held by a budget at \"{$step}\"", run: run_name(run), step: step)

  def line(%{state: :waiting, waits_for: {:needs, what}, step_name: step} = run),
    do:
      gettext("{$run} · waits at \"{$step}\": {$what}",
        run: run_name(run),
        step: step,
        what: what
      )

  def line(%{state: :waiting, waits_for: {:outside, who}, step_name: step} = run),
    do:
      gettext("{$run} · waits at \"{$step}\" for {$who}",
        run: run_name(run),
        step: step,
        who: who
      )

  def line(%{state: :waiting, waits_for: :called, step_name: step} = run),
    do:
      gettext("{$run} · waits at \"{$step}\" for the workflow it runs",
        run: run_name(run),
        step: step
      )

  def line(%{state: :held, waits_for: {:needs, what}} = run),
    do: gettext("{$run} · waits to start: {$what}", run: run_name(run), what: what)

  def line(%{state: :held} = run),
    do: gettext("{$run} · waits its turn", run: run_name(run))

  def line(%{state: :waiting, step_name: step} = run),
    do: gettext("{$run} · waits at \"{$step}\"", run: run_name(run), step: step)

  def line(%{step_name: nil} = run), do: gettext("{$run} · starting", run: run_name(run))

  def line(%{step_name: step} = run),
    do: gettext("{$run} · running \"{$step}\"", run: run_name(run), step: step)

  @doc ~s(A drawn run's name: "Sandbox run #12" or "Run #12".)
  @spec run_name(map()) :: String.t()
  def run_name(%{sandbox: true} = run),
    do: gettext("Sandbox run {$number}", number: Words.number(run))

  def run_name(run), do: gettext("Run {$number}", number: Words.number(run))

  # A waiting run waits for a person when the step it waits at asks one: a step of the `:human`
  # kind, or one whose own card is open (an agent that asks before it uses a tool; one read, only
  # then), and for a budget when that wait is one. A delay, a retry's pause or a group's join waits
  # for its time.
  defp waits_for(%{state: :waiting, current_step_id: id} = run, step_runs) do
    waiting =
      step_runs
      |> Enum.filter(&(&1.step_id == id and &1.state == :waiting))
      |> List.last()

    case waiting && (human?(waiting) or open_wait(run, id)) do
      true -> :person
      %{purpose: _purpose} = wait -> waits_on(wait, run.site_id)
      _no -> :time
    end
  end

  defp waits_for(%{state: :held, held_for: :needs} = run, _step_runs),
    do: needs(run.needs, run.site_id)

  defp waits_for(_run, _step_runs), do: nil

  defp waits_on(%{kind: :decision}, _site_id), do: :person
  defp waits_on(%{kind: :subflow}, _site_id), do: :called
  defp waits_on(%{purpose: :budget}, _site_id), do: :budget
  defp waits_on(%{purpose: :needs, needs: needs}, site_id), do: needs(needs, site_id)
  defp waits_on(%{purpose: :outside, outside_for: who}, _site_id), do: {:outside, who}

  # In words, or its own time once what it waited for is back and it goes on in a moment.
  defp needs(needs, site_id) do
    case Needs.missing(needs, site_id) do
      missing when missing == %{} -> :time
      missing -> {:needs, Needs.short(missing)}
    end
  end

  defp human?(%{type: type}) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  # The step's open card, else its open wait for the run it started, room in a budget, a tool that is
  # off or an answer from outside.
  defp open_wait(run, step_id) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(
      run_id == ^run.id and step_id == ^step_id and state == :open and
        (kind in [:decision, :subflow] or purpose in [:budget, :needs, :outside])
    )
    |> Ash.Query.select([:id, :kind, :purpose, :needs, :outside_for])
    |> Ash.Query.sort(kind: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: run.site_id, authorize?: false)
  end

  # A step still said to run or wait in a run that ended goes on no more, and a failed one the run
  # still stands at waits for its next try.
  defp stands(%{state: open}, %{state: ended})
       when open in [:running, :waiting] and ended in [:failed, :cancelled],
       do: :not_reached

  defp stands(%{state: :failed, step_id: id}, %{state: going, current_step_id: id})
       when going in [:running, :waiting],
       do: :waiting

  defp stands(%{state: state} = step_run, run),
    do: if(Page.asks_again?(step_run, run), do: :waiting, else: state(state))

  defp state(:succeeded), do: :done
  defp state(:running), do: :running
  defp state(:waiting), do: :waiting
  defp state(:failed), do: :failed
  defp state(_other), do: :not_reached

  defp step_name(%{current_step_id: nil}, _actor), do: nil

  defp step_name(%{current_step_id: id, definition: %{"steps" => steps}}, _actor)
       when is_list(steps) do
    Enum.find_value(steps, id, &(&1["id"] == id && &1["name"]))
  end

  # A run pinned to a version keeps no definition of its own: the name comes from the version's.
  defp step_name(%{current_step_id: id} = run, actor) do
    case Ash.load(run, :current_step_name, actor: actor, tenant: run.site_id) do
      {:ok, %{current_step_name: name}} when is_binary(name) -> name
      _unnamed -> id
    end
  end

  @doc """
  The chips beside the title in the top bar (`load/1`'s `chips`): the workflow's project, and its
  site for a master, who reaches every site and so needs to see which one this is.
  """
  @spec chips(map(), map() | nil) :: [map()]
  def chips(workflow, actor) do
    project =
      case workflow do
        %{project: %{name: name}} when is_binary(name) ->
          [%{label: name, title: gettext("Project"), tone: :neutral}]

        _none ->
          []
      end

    site =
      case {workflow, actor} do
        {%{site: %{name: name}}, %{site_id: nil}} when is_binary(name) ->
          [%{label: name, title: gettext("Site"), tone: :info}]

        _site_user ->
          []
      end

    project ++ site
  end

  @doc """
  The words of the Level chip on the top bar's status line: the workflow's autonomy level as it
  opened (`MishkaAutomationWeb.Builder.Document`'s `meta`), "L2 · asks before outside or permanent steps".
  """
  @spec level_label(map()) :: String.t()
  def level_label(state) do
    case level(state) do
      nil -> gettext("Level")
      level -> gettext("L{$n} · {$what}", n: level, what: level_words(level))
    end
  end

  @doc ~s(The Level drawer's heading: "Level 2 · asks before outside or permanent steps".)
  @spec level_title(map()) :: String.t()
  def level_title(state) do
    case level(state) do
      nil -> gettext("Level")
      level -> gettext("Level {$n} · {$what}", n: level, what: level_words(level))
    end
  end

  @doc """
  The workflow's autonomy level on the builder: the overlay's `level`, read as the page opens and
  followed after it (`overlay/3`), else the one the session was opened at (its `meta`); `nil` when
  neither says.
  """
  @spec level(map()) :: 1..4 | nil
  def level(%{overlay: %{level: level}}) when level in 1..4, do: level
  def level(%{session: %{meta: %{level: level}}}) when level in 1..4, do: level
  def level(_state), do: nil

  defp level_words(1), do: gettext("asks before every step")
  defp level_words(2), do: gettext("asks before outside or permanent steps")
  defp level_words(3), do: gettext("today the same as level 2")
  defp level_words(4), do: gettext("runs alone")

  @doc """
  The Level chip's tint: green while a person is asked every time (level 1), amber when the
  workflow runs alone (level 4), blue between.
  """
  @spec level_tone(map()) :: :ok | :info | :warning | :neutral
  def level_tone(state) do
    case level(state) do
      1 -> :ok
      4 -> :warning
      nil -> :neutral
      _between -> :info
    end
  end

  @doc """
  The look of the top bar's Publish button (the kind's `stage state`): `:live` while the draft is
  the live version, `:blocked` while the draft has a finding that holds a publish
  (`MishkaAutomation.Builder.Publishing.holds?/1` of `MishkaAutomationWeb.Builder.Document.problems/2`),
  else `:changes`.

  The draft is the open session's (`ctx.token`) when there is one, else the workflow's stored one,
  as the editor reads the stage before its session is followed.
  """
  @spec stage_state(map()) :: :changes | :blocked | :live
  def stage_state(ctx) do
    case Publishing.stage(ctx) do
      %{changed?: false, live: live} when is_integer(live) -> :live
      _changes -> if blocked?(ctx), do: :blocked, else: :changes
    end
  end

  @doc """
  The words of the top bar's Publish button (the kind's `stage label`): "v3 is live" while the
  draft is the live version, else `MishkaAutomation.Builder.Publishing.label/1` ("Publish v4").
  """
  @spec stage_label(map()) :: String.t()
  def stage_label(ctx) do
    case Publishing.stage(ctx) do
      %{changed?: false, live: live} when is_integer(live) -> gettext("v{$n} is live", n: live)
      _changes -> Publishing.label(ctx)
    end
  end

  defp blocked?(ctx) do
    case document(ctx) do
      {:ok, document} -> document |> Document.problems(ctx) |> Enum.any?(&Publishing.holds?/1)
      :error -> false
    end
  end

  defp document(%{token: token} = ctx) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, session} -> {:ok, session.document_module.dump(session.document)}
      :error -> document(Map.delete(ctx, :token))
    end
  end

  defp document(%{id: id, actor: actor}) when is_binary(id) do
    with {:ok, workflow} <- Publishing.workflow(id, actor),
         {:ok, graph} <- workflow.draft |> Document.to_graph() |> Graph.builder() do
      {:ok, Graph.dump(graph)}
    else
      _unread -> :error
    end
  end

  defp document(_ctx), do: :error

  @doc "The words of the toolbar's button that hides and shows the run."
  @spec toggle_label(map()) :: String.t()
  def toggle_label(%{overlay: %{shown?: false}}), do: gettext("Show the latest run")
  def toggle_label(_state), do: gettext("Hide the latest run")
end
