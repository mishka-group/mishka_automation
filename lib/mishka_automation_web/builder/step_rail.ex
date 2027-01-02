# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepRail do
  @moduledoc """
  The Step tab of the workflow builder's rail (#33), opened when a step is chosen on the canvas.

  The Inspector's head names the step; under it the tab says its type and its group, with Rename,
  Move to another group and Remove the step (which asks first). Remove goes as Delete on the canvas
  does (`MishkaCmsBuilderWeb.Live.GraphCanvas.removal/3`): the last step of a group takes the
  empty group with it and joins its pipes, one undo step. Its chips:

    * **Setup**: the step type's own settings, a gervaz form drawn from the type's guarded_struct
      (`MishkaAutomation.Builder.StepSetup`), saved as you type. Under "+ Value from a step", the
      values of the earlier steps as chips (#250): a press puts `{{path}}` at the caret of the text
      setting last typed in, through the builder's `PbSeoFields` hook (a caret is something
      `Phoenix.LiveView.JS` cannot read), and the setting's own save keeps it. A Run a Lua script step adds
      the help of what a script may call (`MishkaAutomationWeb.Builder.ScriptHelp`) and its Test
      run (`MishkaAutomationWeb.Builder.ScriptTryPart`);
    * **Guard**: what the workflow's level means for this step, its timeout, its tries and, in a
      group that runs in order, "If it still fails" (`MishkaAutomation.Builder.StepGuard`), saved
      as you type;
    * **Sandbox**: what a sandbox run does with the step (`MishkaAutomation.Builder.StepSandbox`),
      saved as you type, under what to set up before a try
      (`MishkaAutomation.Engine.Sandbox.Ready`);
    * **Logs**: what the step did in its latest runs (`MishkaAutomationWeb.Builder.StepLogs`).

  A step that is not set up yet opens on its Setup when it is chosen, whatever chip was open for the
  step before, so an Audit row's press lands where its settings are.

  When a trigger is chosen (`MishkaAutomationWeb.Builder.TriggerPart`), the tab sets up what it
  starts on ("Starts as"): the settings of its kind and, for the main start, the workflow's own
  time limit for a run (`MishkaAutomation.Builder.RunLimit`), both saved as you type. It has no
  Rename or Move: a Triggers tile in the library sets another way to start. A start other than
  the main one has "Remove this start" (`TriggerPart.remove_start/2`), one undo step; when other
  lines meet into its line, a window names them first (`FormWindow.RemoveStart`).

  The typed forms keep their first values while the same step is chosen, so a change that comes
  back from the session does not start them over under the person typing. They start over when
  another step is chosen, when the trigger becomes another kind, when the canvas shows another
  snapshot (`MishkaAutomationWeb.Builder.Snapshot.looked/1`), so "Look at it" shows that
  version's fields, and when the step's data is changed from anywhere but these forms: the code
  drawer, undo and redo, a step of the History (`MishkaAutomation.Builder.Typed.edited/3`). The
  forms then open again under a new id with the step's values as they are now.

  A step type may draw the part before Guard itself, with chips of its own
  (`c:MishkaAutomation.StepType.inspector/0`, `MishkaAutomationWeb.Builder.StepInspector`), as the AI
  steps do. A press on another chip opens its form on the step's settings as they are then.

  Another extension adds a chip of its own as a rail tab on `builder:rails`, naming the kind's key
  in `editors` (`MishkaAutomationWeb.Builder.WorkflowKind`).
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomationWeb.Builder.Parts

  alias MishkaAutomation.Builder.{
    KnowledgeSetup,
    SetupForm,
    SetupNeed,
    StepChecks,
    Typed,
    WorkflowKnowledge
  }

  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Decisions
  alias MishkaAutomation.Engine.Sandbox
  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomation.Evals.{Packs, Profile}
  alias MishkaAutomation.Knowledge.{StepMemories, StepNotes, Systems}
  alias MishkaAutomation.{People, PipeKind, Plugins}
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomation.Script.Help
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Workflow.{Answerers, Called}
  alias MishkaAutomationWeb.Builder.AnswerShapePart
  alias MishkaAutomationWeb.Builder.{Document, FormWindow, Guard, Library, Snapshot, TriggerPart}
  alias MishkaAutomationWeb.Builder.Values
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilderWeb.Live.{GraphCanvas, KindHost}
  alias Phoenix.LiveView.JS

  @shown_values 12

  # The component id the editor's page draws this tab with.
  @rail "pb-kind-rail-step"

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, chip: "setup", form: nil, removing?: false, kept: nil)}

  @doc "Opens the chip `chip` of the mounted rail with the component id `id`, the editor's own without one."
  @spec open_chip(String.t(), String.t()) :: :ok
  def open_chip(id \\ @rail, chip), do: send_update(__MODULE__, id: id, open_chip: chip)

  @impl true
  def update(%{open_chip: chip}, socket), do: {:ok, socket |> chosen(chip) |> known_chip()}

  def update(%{reopen: true}, socket),
    do: {:ok, Parts.reopened(socket, &keep_defaults/2)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> chosen_step(selected(assigns.session))
      |> keep_defaults()
      |> known_chip()
      |> offering()
      |> from_outside()
      |> Parts.close_when_watching(form: nil, removing?: false)

    {:ok, new_socket}
  end

  # "Remove the step" asks about the step it was pressed on: another one chosen takes the question back.
  # One that names another workflow to run since has its card name that one (`MishkaAutomationWeb.Builder.Live`).
  defp chosen_step(%{assigns: %{step: %{id: id} = was}} = socket, %{id: id} = step) do
    if Called.of_node(step) not in [nil, Called.of_node(was)],
      do: send(self(), :automation_called)

    assign(socket, :step, step)
  end

  defp chosen_step(socket, step), do: assign(socket, step: step, removing?: false)

  # A chip the step's type does not have, open for the step before, gives way to its Setup.
  defp known_chip(%{assigns: %{step: %{type: type} = step, chip: chip}} = socket) do
    case List.keymember?(chips(step, inspector(type)), chip, 0) do
      true -> socket
      false -> assign(socket, :chip, "setup")
    end
  end

  defp known_chip(socket), do: socket

  # Another chip's forms open on the settings as they are now, not as they were when the step was
  # chosen: what one chip changed is never put back by the next. The same chip keeps its forms.
  defp chosen(%{assigns: %{chip: chip}} = socket, chip), do: socket

  defp chosen(%{assigns: %{step: step, kept: %{typed?: true, round: round}}} = socket, chip)
       when is_map(step),
       do: socket |> assign(:chip, chip) |> keep_defaults(round) |> offering() |> from_outside()

  defp chosen(socket, chip), do: socket |> assign(:chip, chip) |> offering() |> from_outside()

  # What of its packs runs on the profile each is on, known once the Checks were opened.
  defp running(%{chip: "checks", step: step, kept: %{checks: %{offered: offered}}}),
    do: Packs.running((step.data || %{})["checks"] || [], offered)

  defp running(_not_read), do: []

  # The packs of checks the site has are read as the Checks are opened, once for each opening.
  # One of checks of code needs a step that has a place for code, and a server runner.
  defp offering(
         %{assigns: %{chip: "checks", step: step, kept: %{checks: checks} = kept}} = socket
       )
       when not is_map_key(checks, :offered) do
    packs = Packs.offered(checks.site_id, checks.workflow_id)
    kept_out = kept_out(step, checks.site_id)
    offered = if kept_out, do: Enum.reject(packs, &Packs.of_code?/1), else: packs
    why = if offered != packs and StepType.places?(step.type), do: kept_out

    assign(socket, :kept, %{kept | checks: Map.merge(checks, %{offered: offered, kept_out: why})})
  end

  defp offering(socket), do: socket

  # What the words from outside the step will read change, for the Guard chip alone, which says it.
  defp from_outside(%{assigns: %{chip: "guard", step: %{id: id}, kept: %{} = kept}} = socket)
       when not is_map_key(kept, :outside) do
    outside =
      socket.assigns.session.document
      |> Document.to_draft()
      |> Guard.outside(kept.setup.site_id, kept.setup.workflow_id)

    assign(socket, :kept, Map.put(kept, :outside, outside[id]))
  end

  defp from_outside(socket), do: socket

  # Why the packs that check code are not offered to `step`, or nil when they are.
  defp kept_out(step, site_id) do
    cond do
      !StepType.place?(step.type, (step.data || %{})["settings"]) ->
        gettext("The packs that check code are offered once this step has a repository.")

      is_nil(Checks.place(site_id)) ->
        gettext("The packs that check code are offered once this site has a server runner.")

      true ->
        nil
    end
  end

  defp selected(%{selection: {:node, id}, document: graph}) do
    case Graph.get(graph, id) do
      %Graph.Node{} = node -> node
      _gone -> nil
    end
  end

  defp selected(_session), do: nil

  defp keep_defaults(%{assigns: %{step: nil}} = socket), do: assign(socket, :kept, nil)

  defp keep_defaults(
         %{assigns: %{step: step, kept: %{key: key} = kept, session: session}} = socket
       )
       when key != nil do
    case {kept_key(step, session), Typed.edited(session, kept.mark, step.data)} do
      {^key, :same} -> socket
      {^key, :typed} -> assign(socket, :kept, typed(kept, socket.assigns))
      {^key, :moved} -> socket |> assign(:kept, nil) |> keep_defaults(kept.round + 1)
      _other -> keep_defaults(assign(socket, :kept, nil))
    end
  end

  defp keep_defaults(socket), do: socket |> keep_defaults(0) |> opened_on()

  # What was typed changes what the step does only for the Guard chip, which says it: read there
  # alone, since a tool of an outside server costs a query.
  defp typed(kept, %{chip: "guard", step: step}) do
    facts = Guard.facts(info(step.type), step.data, kept.setup.site_id)

    Map.delete(%{kept | mark: Typed.mark(step.data), typed?: true, facts: facts}, :outside)
  end

  defp typed(kept, %{step: step}), do: %{kept | mark: Typed.mark(step.data), typed?: true}

  # Another step chosen that is not set up yet (as an Audit row's press chooses it) opens on its
  # Setup, where the settings it misses and who answers it are.
  defp opened_on(%{assigns: %{step: %{type: type, data: data}, session: session}} = socket)
       when is_binary(type) and type != "trigger" do
    step = %{"type" => type, "settings" => (data || %{})["settings"] || %{}}

    case Library.set_up?(step, Document.answerers(session.document)) do
      true -> socket
      false -> assign(socket, :chip, "setup")
    end
  end

  defp opened_on(socket), do: socket

  defp keep_defaults(
         %{assigns: %{step: step, session: session, current_user: user}} = socket,
         round
       ) do
    data = step.data || %{}

    base = %{
      token: session.token,
      actor: user,
      script_writer?: ScriptWriter.writer?(user),
      looked: Snapshot.looked(session),
      site_id: (session.meta || %{})[:site_id] || session.site_id,
      workflow_id: session.resource_id,
      part_id: step.id,
      opened: Typed.opening(),
      reopens: {__MODULE__, socket.assigns.id}
    }

    assign(socket, :kept, %{
      key: kept_key(step, session),
      mark: Typed.mark(step.data),
      typed?: false,
      round: round,
      id: step.id,
      facts: Guard.facts(info(step.type), data, base.site_id),
      run_limit:
        Map.merge(base, %{
          max_run_seconds: TriggerPart.run_limit(step),
          site_limit: site_limit(session)
        }),
      setup:
        base
        |> Map.merge(setup(step, data))
        |> Map.merge(%{round: round, starts: starts(step, session)})
        |> Map.put(:group_runs_on, Document.runs_on(session.document, step.container))
        |> Map.put(:workflow_people, workflow_people(step, session, user))
        |> Map.merge(readable(step, session))
        |> completing(step.type)
        |> remembering(step.type, data)
        |> SetupNeed.put(),
      guard:
        Map.merge(base, %{
          timeout_seconds: data["timeout_seconds"] || 300,
          attempts: get_in(data, ["retry", "max_attempts"]),
          fallback: data["fallback"],
          review: data["review"] || "level",
          ends_on: data["ends_on"] || [],
          own_ends: own_ends(step.type, data["settings"]),
          asks_itself?: asks_itself?(step.type),
          in_order?: in_order?(session.document, step),
          round: round
        }),
      checks: base |> Map.merge(checked(step.type, data)) |> Map.put(:round, round),
      sandbox: base |> Map.merge(sandbox(info(step.type), data)) |> Map.put(:round, round)
    })
  end

  # What the form of its checks opens with, `had` the checks as the draft holds them.
  defp checked(type, data) do
    had = data["checks"] || []

    had
    |> StepChecks.opened(StepChecks.looks(type, data["settings"]))
    |> Map.put(:had, had)
  end

  # A Lua step's code box completes what a script may call on the site
  # (`MishkaAutomationWeb.UIAdapter.textarea/1`): read once here, as the step is chosen, rather
  # than each time the box is drawn again while its code is typed.
  defp completing(%{site_id: site_id} = defaults, type) do
    case type == MishkaAutomation.Plugins.key(MishkaAutomation.StepType.Script) do
      true -> Map.put(defaults, :completions, %{script: Help.completions(:script, site_id)})
      false -> defaults
    end
  end

  # A Knowledge step's memory pickers and its Knowledge lines read the memories the person may
  # read once, as the step is chosen, each with the database that keeps its notes (`systems`,
  # the memory's system by its id, for the databases the header names); Keep a note's "Keep it
  # in" the ones they may keep notes in. A memory the step names that takes no notes from the
  # person stays in the list with its name and why, so the box shows what is saved; the Audit
  # says to pick another.
  defp remembering(defaults, "knowledge.save", data) do
    readable = KnowledgeSetup.readable(defaults)
    memories = KnowledgeSetup.labelled(readable)
    writable = KnowledgeSetup.writable_choices(defaults)

    defaults
    |> Map.merge(%{memories: memories, systems: Map.new(readable, &{&1.id, &1.system})})
    |> Map.put(
      :writable,
      writable ++ kept_unwritable(get_in(data, ["settings", "memory_id"]), memories, writable)
    )
  end

  defp remembering(defaults, "knowledge." <> _rest, _data) do
    readable = KnowledgeSetup.readable(defaults)

    Map.merge(defaults, %{
      memories: KnowledgeSetup.labelled(readable),
      systems: Map.new(readable, &{&1.id, &1.system})
    })
  end

  defp remembering(defaults, _type, _data), do: defaults

  defp kept_unwritable(id, memories, writable) when is_binary(id) and id != "" do
    case {List.keyfind(writable, id, 1), List.keyfind(memories, id, 1)} do
      {nil, {name, ^id}} -> [{gettext("{$memory} (takes no notes)", memory: name), id}]
      _offered_or_gone -> []
    end
  end

  defp kept_unwritable(_id, _memories, _writable), do: []

  @doc """
  The builder inspector's "Knowledge it reads" and "Knowledge it writes" of a Knowledge step, or of
  a step that adds notes before it asks or keeps its answer after (`notes` and `keep`),
  (`step`'s type and its settings), in words, from what the step and the workflow's `knowledge`
  name (`MishkaAutomation.Knowledge.StepMemories`) and the `memories` (`{label, id}`) the person
  may read; nil for a step that does neither.
  """
  @spec knowledge_lines(map(), map(), [{String.t(), String.t()}]) ::
          {String.t(), String.t()} | nil
  def knowledge_lines(%{type: "knowledge.search", data: data}, knowledge, memories) do
    settings = (data || %{})["settings"] || %{}
    {reads_words(settings["memory_ids"], knowledge, memories), gettext("Nothing")}
  end

  def knowledge_lines(%{type: "knowledge.save", data: data}, knowledge, memories) do
    settings = (data || %{})["settings"] || %{}
    {gettext("Nothing"), writes_words(settings["memory_id"], knowledge, memories)}
  end

  # A step that takes notes before it runs, or leaves one after it (`MishkaAutomation.Knowledge.StepNotes`).
  def knowledge_lines(%{type: type, data: %{"settings" => %{} = settings}}, knowledge, memories) do
    lessons? = StepNotes.reads_lessons?(%{"type" => type, "settings" => settings})

    case {before(settings["notes"], lessons?, knowledge, memories), settings["keep"]} do
      {nil, %{"on" => true} = keep} -> {gettext("Nothing"), kept(keep, knowledge, memories)}
      {nil, _off} -> nil
      {reads, keep} -> {reads, kept(keep, knowledge, memories)}
    end
  end

  def knowledge_lines(_step, _knowledge, _memories), do: nil

  defp before(%{"on" => true} = notes, true, knowledge, memories),
    do:
      gettext("{$notes}, and the approved lessons in its reach",
        notes: reads_words(notes["memory_ids"], knowledge, memories)
      )

  defp before(%{"on" => true} = notes, false, knowledge, memories),
    do: reads_words(notes["memory_ids"], knowledge, memories)

  defp before(_off, true, _knowledge, _memories),
    do: gettext("The approved lessons in its reach")

  defp before(_off, false, _knowledge, _memories), do: nil

  defp kept(%{"on" => true}, knowledge, memories), do: writes_words(nil, knowledge, memories)
  defp kept(_off, _knowledge, _memories), do: gettext("Nothing")

  defp reads_words(memory_ids, knowledge, memories) do
    case StepMemories.reads(memory_ids, knowledge["reads"]) do
      nil -> gettext("Every memory the run's person may read")
      [] -> gettext("None: the step names no memory the workflow reads")
      ids -> Enum.map_join(ids, ", ", &memory_name(&1, memories))
    end
  end

  defp writes_words(memory_id, knowledge, memories) do
    case StepMemories.writes(memory_id, knowledge["writes"]) do
      nil -> gettext("Its project's memory")
      id -> memory_name(id, memories)
    end
  end

  @doc """
  The databases a Knowledge step reads or keeps its note in, as the inspector's header names
  them (`MishkaAutomation.Knowledge.Systems.short/1`), from what the step and the workflow's
  `knowledge` name and `systems`, each readable memory's system by its id; `[]` when that is
  the built-in one alone, or for a step of another type. A search that names no memory reads
  every one the person may read, so every database they are kept in.
  """
  @spec databases(map(), map(), %{String.t() => String.t()}) :: [String.t()]
  def databases(%{type: "knowledge.search", data: data}, knowledge, systems) do
    settings = (data || %{})["settings"] || %{}

    case StepMemories.reads(settings["memory_ids"], knowledge["reads"]) do
      nil -> systems |> Map.values() |> shown()
      ids -> systems |> Map.take(ids) |> Map.values() |> shown()
    end
  end

  def databases(%{type: "knowledge.save", data: data}, knowledge, systems) do
    settings = (data || %{})["settings"] || %{}

    case StepMemories.writes(settings["memory_id"], knowledge["writes"]) do
      nil -> []
      id -> systems |> Map.take([id]) |> Map.values() |> shown()
    end
  end

  def databases(_step, _knowledge, _systems), do: []

  defp shown(keys) do
    case Enum.uniq(keys) do
      ["built_in"] ->
        []

      keys ->
        keys |> Enum.sort_by(&(&1 != "built_in")) |> Enum.map(&Systems.short(Systems.get(&1)))
    end
  end

  defp memory_name(id, memories) do
    case List.keyfind(memories, id, 1) do
      {name, _id} -> name
      nil -> gettext("A memory you may not read")
    end
  end

  # A step that asks a person itself (an approval, a question) has no "When a person looks at
  # this step": its card is the look.
  # The outcomes a step has from its settings, each by its name.
  defp own_ends(type, settings) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        for own <- StepType.own_outcomes(module, settings), do: {PipeKind.name(own), own}

      :error ->
        []
    end
  end

  defp asks_itself?(type), do: match?(%{kind: :human}, info(type))

  # Whether the step's group runs its steps in order, where its own "If it still fails" is read.
  defp in_order?(graph, step) do
    case Graph.get(graph, step.container) do
      %Graph.Container{data: data} -> (data || %{})["mode"] in [nil, "in_order"]
      _none -> false
    end
  end

  defp sandbox(nil, _data), do: %{modes: [], outcomes: [], mode: "record"}

  defp sandbox(info, data) do
    choice = MishkaAutomation.Shapes.to_data(data["sandbox"] || %{})
    {:ok, module} = MishkaAutomation.Plugins.fetch(:step_types, info.key)
    answers = StepType.outcomes(module, data["settings"] || %{}) ++ ["error"]
    run = if Sandbox.runs_for_real?(info), do: for_real(info), else: []

    %{
      modes: [{usual(info), "record"}, {gettext("Answer with my outcome"), "answer"}] ++ run,
      outcomes: Enum.map(answers, &{&1, &1}),
      mode: choice["mode"] || "record",
      outcome: choice["outcome"] || hd(answers),
      output: choice["output"] || %{}
    }
  end

  # "Run it for real" says what is real about it: a model call costs money, a step with an effect
  # reaches outside. A step with neither runs so anyway.
  defp for_real(%{kind: :ai}),
    do: [{gettext("Run it for real (calls the model, costs money)"), "run"}]

  defp for_real(%{effect: :none}), do: []
  defp for_real(_info), do: [{gettext("Run it for real"), "run"}]

  defp usual(%{kind: :ai}), do: gettext("Write it down, call no model")

  defp usual(%{kind: :human, outcomes: [first | _]}),
    do: gettext("Answer \"{$outcome}\" at once", outcome: first)

  defp usual(%{effect: :none, waits: true}), do: gettext("Wait for real")
  defp usual(%{effect: :none}), do: gettext("Run it as usual")
  defp usual(_info), do: gettext("Write it down, send nothing")

  defp ready(%{chip: "sandbox", step: step, session: session}) do
    site_id = (session.meta || %{})[:site_id] || session.site_id
    session.document |> Document.to_draft() |> Ready.step_lines(step.id, site_id: site_id)
  end

  defp ready(_assigns), do: []

  @doc "The site's run limit in words, what a workflow's own empty limit takes."
  @spec site_limit(map()) :: String.t()
  def site_limit(session) do
    site_id = (session.meta || %{})[:site_id] || session.site_id
    duration(MishkaAutomation.Settings.Defaults.get(site_id).runs.max_seconds)
  end

  @doc ~s(A run limit in words: "no limit", "1 day", "3 hours", "90 seconds".)
  @spec duration(non_neg_integer()) :: String.t()
  def duration(0), do: gettext("no limit")

  def duration(seconds) when rem(seconds, 86_400) == 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
        count: div(seconds, 86_400)
      )

  def duration(seconds) when rem(seconds, 3600) == 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 hour}}\n* {{{$count} hours}}",
        count: div(seconds, 3600)
      )

  def duration(seconds),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 second}}\n* {{{$count} seconds}}",
        count: seconds
      )

  defp kept_key(%{type: "trigger"} = step, session),
    do: {step.id, TriggerPart.of_node(step)["type"], Snapshot.looked(session)}

  defp kept_key(step, session),
    do:
      {step.id, step.type, Snapshot.looked(session),
       Document.runs_on(session.document, step.container), Document.answerers(session.document)}

  # A Choose a path rule may read trigger.start, so its Setup names the starts.
  defp starts(%{type: "condition"}, session), do: Document.start_names(session.document)
  defp starts(_step, _session), do: []

  # The workflow's people in words, as `user` may read their names, for a step that asks them where
  # it names nobody; nil for none. One query, and only when a step that may ask names people.
  defp workflow_people(%{type: type}, session, user) do
    case Answerers.asks?(type) && Document.answerers(session.document) do
      [_one | _more] = asked ->
        Decisions.People.who(
          asked,
          People.by_id(Decisions.People.named_ids(%{asked: asked}), user)
        )

      _nobody ->
        nil
    end
  end

  # Whether a Choose a path step has anything before it to read (`Values.earlier/2`), so its
  # Setup can say to add a step first when it has not.
  defp readable(%{type: "condition", id: id}, session),
    do: %{readable?: Values.earlier(session.document, id) != []}

  defp readable(_step, _session), do: %{}

  defp setup(%{type: "trigger"} = step, _data) do
    trigger = TriggerPart.of_node(step)
    settings_module = TriggerPart.settings_module(trigger)
    settings = Typed.chosen(trigger["settings"] || %{}, settings_module)
    form = SetupForm.ask(settings_module, :setup_form, [], Typed.setup_form(nil))

    form
    |> Typed.setup_values(settings)
    |> Map.merge(%{
      form: form,
      settings_module: settings_module,
      settings: settings,
      path: ["trigger", "settings"]
    })
  end

  defp setup(step, data) do
    settings = data["settings"] || %{}

    case Typed.setup_defaults(step.type, settings) do
      {:ok, defaults} -> defaults
      :error -> %{form: Typed.setup_form(nil), settings_module: nil, settings: settings}
    end
  end

  @doc """
  The id of a typed form of the step `id`: `<prefix>-<id>` on the draft, another one while a
  snapshot is looked at (`looked`), so the snapshot's values draw in a form of their own and
  nothing picked on the draft's form lingers in it, and another for each time the step's data was
  changed outside the form (`round`), so the form opens again on the new values.
  """
  @spec form_id(String.t(), String.t(), String.t() | nil, non_neg_integer()) :: String.t()
  def form_id(prefix, id, looked, round \\ 0)
  def form_id(prefix, id, nil, round), do: again("#{prefix}-#{id}", round)

  def form_id(prefix, id, looked, round),
    do: again("#{prefix}-#{id}-look-#{:erlang.phash2(looked)}", round)

  defp again(id, 0), do: id
  defp again(id, round), do: "#{id}-r#{round}"

  @impl true
  def handle_event("chip", %{"chip" => chip}, socket),
    do: {:noreply, socket |> chosen(chip) |> assign(:removing?, false)}

  def handle_event("open", %{"form" => form}, socket) when form in ["move_step", "value_pick"] do
    FormWindow.open(String.to_existing_atom(form), socket.assigns.step.id)
    {:noreply, socket}
  end

  def handle_event("rename", _params, socket),
    do: {:noreply, if_editing(socket, &Function.identity/1)}

  def handle_event("close_form", _params, socket), do: {:noreply, assign(socket, :form, nil)}

  def handle_event("ask_remove", _params, socket),
    do: {:noreply, if_editing(socket, &assign(&1, :removing?, true))}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :removing?, false)}

  def handle_event("confirm_remove_start", _params, socket),
    do: {:noreply, socket |> remove_start() |> assign(:form, nil)}

  def handle_event("remove_start", _params, %{assigns: %{step: step, session: session}} = socket) do
    new_socket =
      case TriggerPart.meeting(session.document, step.id) do
        [] -> remove_start(socket)
        lines -> if_editing(socket, &assign(&1, :form, {:remove_start, lines}))
      end

    {:noreply, new_socket}
  end

  # A set of checks in place of the last one: one undo step, and the form opens again on it.
  def handle_event(
        "profile",
        %{"set" => set},
        %{assigns: %{step: step, session: session}} = socket
      ) do
    name = Enum.find(Profile.names(), &(to_string(&1) == set))
    checks = Profile.put((step.data || %{})["checks"] || [], name)
    ops = [%{"kind" => "set_data", "id" => step.id, "path" => ["checks"], "value" => checks}]

    label =
      plain("default", gettext_noop("Checks of {$part}: {$set}"),
        part: step.label,
        set: Profile.label(name)
      )

    new_socket =
      if_editing(socket, fn socket ->
        case DocumentSession.apply_ops(session.token, ops, label,
               actor: socket.assigns.current_user,
               params: %{"id" => session.resource_id}
             ) do
          {:ok, _session} -> socket
          {:error, reason} when is_binary(reason) -> Parts.say(socket, :error, reason)
          {:error, _reason} -> Parts.say(socket, :error, gettext("It stays."))
        end
      end)

    {:noreply, new_socket}
  end

  def handle_event("remove", _params, %{assigns: %{step: step, session: session}} = socket) do
    user = socket.assigns.current_user
    params = %{"id" => session.resource_id}
    ctx = KindHost.ctx(user, params, session.token)
    removal = GraphCanvas.removal(session, {:node, step.id}, ctx)

    new_socket =
      case DocumentSession.apply_ops(session.token, removal.ops, removal.label,
             actor: user,
             params: params
           ) do
        {:ok, _session} -> Parts.say(socket, :info, removed_words(removal, step), undo: true)
        {:error, reason} when is_binary(reason) -> Parts.say(socket, :error, reason)
        {:error, _reason} -> Parts.say(socket, :error, gettext("It stays."))
      end

    {:noreply, assign(new_socket, :removing?, false)}
  end

  defp if_editing(%{assigns: %{session: session}} = socket, change),
    do: Parts.if_editing(socket, session.token, change)

  defp removed_words(%{emptied: nil}, step),
    do: gettext("\"{$step}\" was removed from the draft.", step: step.label)

  defp removed_words(%{label: label}, _step), do: gettext("{$change}.", change: label)

  @doc """
  Removes the start the Step tab shows, through the editor's session as one undo step
  (`MishkaAutomationWeb.Builder.TriggerPart.remove_start/2`), and says so or why not. Hands
  `socket` back.
  """
  @spec remove_start(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def remove_start(%{assigns: %{step: step, session: session, current_user: user}} = socket) do
    outcome =
      with {:ops, ops, label} <- TriggerPart.remove_start(session.document, step.id) do
        DocumentSession.apply_ops(session.token, ops, label,
          actor: user,
          params: %{"id" => session.resource_id, "remove_start" => step.id}
        )
      end

    case outcome do
      {:ok, _session} ->
        Parts.say(
          socket,
          :info,
          gettext("The start \"{$start}\" was removed.",
            start: TriggerPart.start_name(session.document, step)
          ),
          undo: true
        )

      {:error, reason} ->
        Parts.say(socket, :error, if(is_binary(reason), do: reason, else: gettext("It stays.")))
    end
  end

  @doc """
  What the Inspector's head shows of the chosen step (`MishkaCmsBuilderWeb.Live.KindParts.head/2`):
  its type's icon and colours, and under its name what it is and its group, "AI agent · in group
  "Main"". A start's says that it starts the workflow there. Nil when no step is chosen.
  """
  @spec head(map()) :: map() | nil
  def head(%{session: %{selection: {:node, id}, document: document}}) do
    case Graph.get(document, id) do
      %Graph.Node{} = step -> head_of(step, Graph.get(document, step.container))
      _gone -> nil
    end
  end

  def head(_nothing_chosen), do: nil

  defp head_of(step, group) do
    {icon, {tile, ink}} = look(step)
    assigns = %{step: step, group: group}

    %{
      svg: Icons.path(icon),
      tile: tile,
      ink: ink,
      line: ~H"<.says step={@step} group={@group} />"
    }
  end

  defp look(%{type: "trigger"} = step),
    do: {TriggerPart.icon(TriggerPart.of_node(step)["type"]), Library.colours("trigger")}

  defp look(%{type: type}), do: {Library.icon(type), Library.colours(Library.tone(type))}

  attr(:step, :map, required: true)
  attr(:group, :map, default: nil)

  # What the step is and where it stands, the line under its name.
  defp says(%{step: %{type: "trigger"}} = assigns) do
    ~H"""
    {gettext("Trigger · starts the workflow in \"{$group}\"", group: @group && @group.label)}
    """
  end

  defp says(assigns) do
    ~H"""
    <MishkaAutomationWeb.StepType.Parts.type_link
      key={@step.type}
      class="font-semibold"
      testid="step-rail-type"
    >
      {called(@step.type)}
    </MishkaAutomationWeb.StepType.Parts.type_link>
    {gettext("· in group \"{$group}\"", group: @group && @group.label)}
    """
  end

  # An AI step that holds tools for its model is an agent; any other type goes by its name.
  defp called(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info() |> called(Plugins.values(module).settings)
      :error -> type
    end
  end

  defp called(%{kind: :ai}, settings) do
    case settings && Map.has_key?(struct(settings), :tools) do
      true -> gettext("AI agent")
      _asks_once -> gettext("AI step")
    end
  end

  defp called(%{label: label}, _settings), do: label

  @impl true
  def render(%{step: nil} = assigns) do
    ~H"""
    <div
      id={@id}
      class="p-4 text-[12.5px] font-medium text-(--pb-text-hint)"
      data-testid="step-rail-empty"
    >
      {gettext("Choose a step on the canvas to set it up.")}
    </div>
    """
  end

  def render(%{step: %{type: "trigger"}} = assigns) do
    trigger = TriggerPart.of_node(assigns.step)
    assigns = assign(assigns, trigger: trigger, main?: TriggerPart.main?(assigns.step))

    ~H"""
    <div id={@id} data-testid="trigger-rail" class="flex flex-col">
      <div :if={not @main?} class="flex border-b border-(--pb-divider) px-4 py-3">
        <Parts.small id="trigger-remove-start" click="remove_start" target={@myself} danger>
          {gettext("Remove this start")}
        </Parts.small>
      </div>

      <div class="px-4 py-3" data-testid="trigger-setup">
        <p class="mb-2 text-[11.5px] font-medium text-(--pb-text-hint)">
          {gettext(
            "How a run of this workflow starts. To start it another way, press one of the Triggers in the library."
          )}
        </p>
        <p
          :if={is_nil(@kept.setup.settings_module)}
          class="text-[12px] font-medium text-(--pb-text-hint)"
        >
          {gettext("A person starts it by hand, or another workflow does. It has nothing to set up.")}
        </p>
        <Parts.base
          :if={@kept.setup.settings_module}
          form={again("trigger-setup-#{@trigger["type"]}", @kept.round)}
          defaults={@kept.setup}
          mark={@kept.mark}
        />
        <Parts.form_ground :if={@kept.setup.settings_module}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={again("trigger-setup-#{@trigger["type"]}", @kept.round)}
            resource={@kept.setup.form}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.setup}
          />
        </Parts.form_ground>
      </div>

      <div
        :if={@main?}
        class="border-t border-(--pb-divider) px-4 py-3"
        data-testid="trigger-run-limit"
      >
        <Parts.base
          form={again("trigger-run-limit", @kept.round)}
          defaults={@kept.run_limit}
          mark={@kept.mark}
        />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={again("trigger-run-limit", @kept.round)}
            resource={MishkaAutomation.Builder.RunLimit}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.run_limit}
          />
        </Parts.form_ground>
      </div>

      <.live_component
        :if={match?({:remove_start, _lines}, @form)}
        module={FormWindow.RemoveStart}
        id={"#{@id}-remove-start"}
        lines={elem(@form, 1)}
        start={TriggerPart.start_name(@session.document, @step)}
        rail={{__MODULE__, @id}}
      />
    </div>
    """
  end

  def render(assigns) do
    info = info(assigns.step.type)
    inspector = inspector(assigns.step.type)
    fields = FormWindow.text_fields(assigns.step)
    value_fields = value_fields(assigns, fields)

    assigns =
      assign(assigns,
        info: info,
        inspector: inspector,
        chips: chips(assigns.step, inspector),
        profile: Profile.of((assigns.step.data || %{})["checks"] || []),
        running: running(assigns),
        level: MishkaAutomationWeb.Builder.Live.level(assigns) || 2,
        ready: ready(assigns),
        uses: Values.uses(assigns.session.document, assigns.step),
        knowledge:
          knowledge_lines(
            assigns.step,
            WorkflowKnowledge.of(assigns.session.document),
            assigns.kept.setup[:memories] || []
          ),
        databases:
          databases(
            assigns.step,
            WorkflowKnowledge.of(assigns.session.document),
            assigns.kept.setup[:systems] || %{}
          ),
        memory_first?: String.starts_with?(assigns.step.type, "knowledge."),
        gives: Values.gives(assigns.step),
        fields: fields,
        value_fields: value_fields,
        values: earlier_values(assigns, value_fields)
      )

    ~H"""
    <div id={@id} data-testid="step-rail" class="flex flex-col">
      <div class="flex items-start gap-2.5 border-b border-(--pb-divider) px-4 py-3">
        <div class="min-w-0 flex-1">
          <p
            :if={@databases != []}
            class="m-0 mt-1 text-[11.5px] font-semibold text-(--pb-text-3)"
            data-testid="step-rail-databases"
          >
            {databases_words(@step.type, @databases)}
          </p>
          <div class="mt-2 flex flex-wrap gap-1.5">
            <Parts.small
              id="step-rename"
              click={Parts.rename(assigns[:editable?] != false)}
              target={@myself}
            >
              {gettext("Rename")}
            </Parts.small>
            <Parts.small id="step-move" click="open" value="move_step" target={@myself}>
              {gettext("Move to another group")}
            </Parts.small>
            <Parts.small id="step-remove" click="ask_remove" target={@myself} danger>
              {gettext("Remove the step")}
            </Parts.small>
          </div>
        </div>
      </div>

      <div
        :if={is_nil(@info) and @step.type != "trigger"}
        data-testid="step-missing-type"
        role="note"
        class="m-3 rounded-[12px] border border-(--pb-warning-line) bg-(--pb-warning-soft-5) p-3 [&_p]:m-0"
      >
        <p class="text-[12.5px] font-bold text-(--pb-warning-6)">
          {gettext("No installed extension runs the step type {$type}.", type: @step.type)}
        </p>
        <p class="mt-1 text-[11.5px] font-medium text-(--pb-text-3)">
          {gettext(
            "A run stops at this step. Install the extension that adds it again, or remove the step."
          )}
        </p>
      </div>

      <div
        :if={@removing?}
        data-testid="step-remove-ask"
        class="m-3 rounded-[12px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) p-3"
      >
        <p class="m-0 text-[12.5px] font-bold text-(--pb-danger)">
          {gettext("Remove the step \"{$step}\"?", step: @step.label)}
        </p>
        <p class="mt-1 mb-2.5 text-[11.5px] font-medium text-(--pb-danger-6)">
          {gettext(
            "It leaves the draft. Steps after it that read its result will show a missing value until you fix them. The live version is not touched."
          )}
        </p>
        <div class="flex justify-end gap-2">
          <Parts.small id="step-remove-keep" click="keep" target={@myself}>
            {gettext("Keep it")}
          </Parts.small>
          <Parts.small id="step-remove-confirm" click="remove" target={@myself} danger>
            {gettext("Remove it")}
          </Parts.small>
        </div>
      </div>

      <div class="flex flex-wrap gap-1.5 px-4 pt-3" role="tablist">
        <button
          :for={{chip, label} <- @chips}
          type="button"
          role="tab"
          id={"step-chip-#{chip}"}
          aria-selected={to_string(chip == @chip)}
          phx-click="chip"
          phx-value-chip={chip}
          phx-target={@myself}
          class={[
            "h-7 rounded-[8px] border px-2.5 text-[11.5px] font-bold",
            (chip == @chip && "border-(--pb-focus-line) bg-(--pb-focus-soft) text-(--pb-focus)") ||
              "border-(--pb-border) bg-(--pb-float) text-(--pb-text-3)"
          ]}
        >
          {label}
        </button>
      </div>

      <Guard.own_words :if={@chip == "setup"} step={@step.data} class="px-4 pt-3" />

      <.live_component
        :if={@inspector}
        module={@inspector}
        id={"step-inspector-#{@step.id}"}
        rail={@id}
        chip={@chip}
        step={@step}
        session={@session}
        kept={Map.take(@kept, [:setup, :round, :mark])}
        info={@info}
        level={@level}
        uses={@uses}
        gives={@gives}
        values={@values}
        current_user={@current_user}
      />

      <div
        :if={@chip == "setup" and is_nil(@inspector)}
        id={"step-values-#{@step.id}"}
        class="px-4 py-3"
        data-testid="step-setup"
        phx-hook="PbSeoFields"
        data-seo-fields={Enum.join(@value_fields, " ")}
      >
        <p :if={@info} class="mb-2 text-[11.5px] font-medium text-(--pb-text-hint)">
          {@info.summary}
        </p>
        <.flows :if={@info} uses={@uses} gives={@gives} />
        <.knowledge :if={@knowledge} lines={@knowledge} type={@step.type} />
        <.value_pick
          :if={not @memory_first? && @info && @fields != [] && is_nil(@kept.setup[:looked])}
          values={@values}
          myself={@myself}
        />
        <p
          :if={Library.by_hand_note(@step.type)}
          class="mb-2 rounded-[9px] bg-(--pb-subtle) px-2.5 py-2 text-[11.5px] font-medium leading-[1.45] text-(--pb-text-3)"
          data-testid="step-by-hand-note"
        >
          {Library.by_hand_note(@step.type)}
        </p>
        <p
          :if={is_nil(@kept.setup.settings_module)}
          class="text-[12px] font-medium text-(--pb-text-hint)"
        >
          {gettext("This step has nothing to set up.")}
        </p>
        <Parts.base
          :if={@kept.setup.settings_module}
          form={form_id("step-setup", @step.id, @kept.setup.looked, @kept.round)}
          defaults={@kept.setup}
          mark={@kept.mark}
        />
        <Parts.form_ground :if={@kept.setup.settings_module}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={form_id("step-setup", @step.id, @kept.setup.looked, @kept.round)}
            resource={@kept.setup.form}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.setup}
          />
        </Parts.form_ground>
        <.value_pick
          :if={@memory_first? && @info && @fields != [] && is_nil(@kept.setup[:looked])}
          values={@values}
          myself={@myself}
        />
        <.live_component
          :if={@step.type == "script.lua"}
          module={MishkaAutomationWeb.Builder.ScriptHelp}
          id={"script-help-#{@step.id}"}
          place={:script}
          site_id={@kept.setup.site_id}
          current_user={@current_user}
        />
        <.live_component
          :if={@step.type == "script.lua"}
          module={MishkaAutomationWeb.Builder.ScriptTryPart}
          id={"script-try-#{@step.id}"}
          step={@step}
          session={@session}
          current_user={@current_user}
        />
      </div>

      <div
        :if={@chip == "checks"}
        class="flex flex-col gap-2.5 px-4 py-3"
        data-testid="step-checks"
      >
        <p class="m-0 text-[12px] font-medium text-(--pb-text-hint)">
          {gettext("A step is done when its checks pass, not when the model says so.")}
        </p>
        <div
          :if={@info && @info.kind in [:ai, :agent] && is_nil(@kept.checks.looked)}
          role="group"
          aria-label={gettext("How much of its packs is on")}
          class="flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]"
        >
          <button
            :for={name <- Profile.names()}
            type="button"
            id={"step-checks-set-#{name}"}
            phx-click="profile"
            phx-value-set={name}
            phx-target={@myself}
            aria-pressed={to_string(name == @profile)}
            class={[
              "h-7 min-w-0 flex-1 cursor-pointer rounded-[7px] border-0 text-[11.5px] font-bold",
              (name == @profile && "bg-(--pb-float) text-(--pb-ink) shadow-sm") ||
                "bg-transparent text-(--pb-text-3)"
            ]}
          >
            {Profile.label(name)}
          </button>
        </div>
        <Parts.base
          form={form_id("step-checks", @step.id, @kept.checks.looked, @kept.round)}
          defaults={@kept.checks}
          mark={@kept.mark}
        />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={form_id("step-checks", @step.id, @kept.checks.looked, @kept.round)}
            resource={StepChecks}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.checks}
          />
        </Parts.form_ground>
        <ul
          :if={@running != []}
          class="m-0 flex list-none flex-col gap-1 p-0 text-[11.5px] font-medium text-(--pb-text-3)"
          data-testid="step-checks-running"
        >
          <li :for={pack <- @running}>
            {gettext("{$pack}: {$on} of {$all} checks run on {$profile}.",
              pack: pack.name,
              on: pack.on,
              all: pack.all,
              profile: Profile.label(pack.profile)
            )}
          </li>
        </ul>
        <p
          :if={@kept.checks[:kept_out]}
          class="m-0 text-[11.5px] font-medium text-(--pb-text-3)"
          data-testid="step-checks-no-code"
        >
          {@kept.checks.kept_out}
        </p>
        <p
          class="m-0 text-[11.5px] font-medium text-(--pb-text-hint)"
          data-testid="step-checks-line"
        >
          {fails_line(@info)}
        </p>
        <a
          :if={Features.on?(:checks)}
          href={Routes.checks_path()}
          class="self-start text-[11.5px] font-bold text-(--pb-focus) no-underline hover:underline"
          data-testid="step-checks-page"
        >
          {gettext("Check packs and findings")}
        </a>
        <.live_component
          :if={AnswerShapePart.for?(@step)}
          module={AnswerShapePart}
          id={"answer-shape-#{@step.id}"}
          step={@step}
          session={@session}
          current_user={@current_user}
        />
      </div>

      <div :if={@chip == "guard"} class="px-4 py-3" data-testid="step-guard">
        <Guard.level_box
          level={@level}
          info={@info}
          facts={@kept.facts}
          step={@step.data}
          outside={@kept[:outside]}
        />
        <Parts.base
          form={form_id("step-guard", @step.id, @kept.guard.looked, @kept.round)}
          defaults={@kept.guard}
          mark={@kept.mark}
        />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={form_id("step-guard", @step.id, @kept.guard.looked, @kept.round)}
            resource={MishkaAutomation.Builder.StepGuard}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.guard}
          />
        </Parts.form_ground>
      </div>

      <div :if={@chip == "sandbox"} class="px-4 py-3" data-testid="step-sandbox">
        <MishkaAutomationWeb.Builder.Parts.sandbox_lines lines={@ready} />
        <Parts.base
          form={form_id("step-sandbox", @step.id, @kept.sandbox.looked, @kept.round)}
          defaults={@kept.sandbox}
          mark={@kept.mark}
        />
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={form_id("step-sandbox", @step.id, @kept.sandbox.looked, @kept.round)}
            resource={MishkaAutomation.Builder.StepSandbox}
            current_user={@current_user}
            submit={:external}
            defaults={@kept.sandbox}
          />
        </Parts.form_ground>
      </div>

      <div :if={@chip == "logs"} class="px-4 py-3">
        <.live_component
          module={MishkaAutomationWeb.Builder.StepLogs}
          id={"step-logs-#{@step.id}"}
          step={@step}
          session={@session}
          current_user={@current_user}
        />
      </div>
    </div>
    """
  end

  attr(:lines, :any, required: true)
  attr(:type, :string, default: nil)

  @doc """
  A step's "Knowledge it reads" and "Knowledge it writes" (`lines`), as the Editor board draws
  them. A Knowledge step's `type` adds a line on how a step reads memories kept in different
  databases; its own memory picker follows at once ("Memories it reads", "Keep it in"), and
  "+ Value from a step" comes after the form. An AI step draws the two lines alone.
  """
  def knowledge(assigns) do
    ~H"""
    <div
      class="mb-2 rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5"
      data-testid="step-knowledge"
    >
      <dl class="m-0 flex flex-col gap-[7px] text-[12px] font-medium">
        <div
          :for={
            {key, label, value} <- [
              {"reads", gettext("Knowledge it reads"), elem(@lines, 0)},
              {"writes", gettext("Knowledge it writes"), elem(@lines, 1)}
            ]
          }
          class="flex justify-between gap-2"
        >
          <dt class="shrink-0 text-(--pb-text-hint)">{label}</dt>
          <dd
            class="m-0 text-right font-bold text-(--pb-text-2)"
            data-testid={"step-knowledge-#{key}"}
          >
            {value}
          </dd>
        </div>
      </dl>
      <p
        :if={@type}
        class="m-0 mt-2 border-t border-(--pb-divider) pt-2 text-[11.5px] font-medium leading-[1.45] text-(--pb-text-3)"
        data-testid="step-knowledge-databases"
      >
        {databases_line(@type)}
      </p>
    </div>
    """
  end

  defp databases_line("knowledge.save"),
    do:
      gettext(
        "Each memory keeps its notes in its own database, named beside it. Pick where this note is kept under Keep it in."
      )

  defp databases_line(_search),
    do:
      gettext(
        "Each memory keeps its notes in its own database, named beside it. A step may read memories kept in different databases: its search reads each and merges the hits, only what the run's person may read. Pick them under Memories it reads."
      )

  defp databases_words("knowledge.save", databases),
    do: gettext("Keeps its note in {$databases}", databases: Enum.join(databases, ", "))

  defp databases_words(_search, databases),
    do: gettext("Reads from {$databases}", databases: Enum.join(databases, ", "))

  attr(:values, :list, required: true)
  attr(:myself, :any, required: true)

  # "+ Value from a step" and the chips of the values before this step.
  defp value_pick(assigns) do
    ~H"""
    <div class="mb-2">
      <Parts.small id="step-value-pick" click="open" value="value_pick" target={@myself}>
        {gettext("+ Value from a step")}
      </Parts.small>
      <.value_chips values={@values} />
    </div>
    """
  end

  attr(:values, :list, required: true)

  @doc """
  The values of the steps before a step as chips: a press puts `{{path}}` at the caret of the text
  setting last typed in, the first one's end when none was (the builder's `PbSeoFields` hook on the
  Setup, which names those settings in `data-seo-fields`), and the setting's own as-you-type save
  keeps it, one undo step. The first twelve are shown; "+ Value from a step" searches them all.
  """
  def value_chips(assigns) do
    assigns =
      assign(assigns,
        shown: Enum.take(assigns.values, @shown_values),
        more: max(length(assigns.values) - @shown_values, 0)
      )

    ~H"""
    <div :if={@values != []} class="mt-2" data-testid="step-values">
      <p class="m-0 mb-1.5 text-[11px] font-semibold text-(--pb-text-hint)">
        {gettext("Put a value where you type:")}
      </p>
      <div class="flex flex-wrap gap-1.5">
        <button
          :for={value <- @shown}
          type="button"
          data-seo-var={"{{" <> value.path <> "}}"}
          data-testid="step-value"
          title={"#{value.from} · #{value.path} · #{value.kind}"}
          class="inline-flex h-6 max-w-full items-center truncate rounded-full border border-(--pb-border) bg-(--pb-float) px-2 text-[10.5px] font-semibold text-(--pb-ink) hover:bg-(--pb-subtle)"
        >
          {Values.words(value)}
        </button>
      </div>
      <p :if={@more > 0} class="m-0 mt-1.5 text-[11px] font-medium text-(--pb-text-hint)">
        {ngettext(
          "And {$count} more: + Value from a step searches them all.",
          "And {$count} more: + Value from a step searches them all.",
          @more,
          count: @more
        )}
      </p>
    </div>
    """
  end

  # The values the Setup's chips offer, read from the open draft's graph: none while the Setup
  # shown has no text setting to put one in.
  defp earlier_values(%{chip: "setup"} = assigns, [_ | _] = _value_fields),
    do: Values.earlier(assigns.session.document, assigns.step.id)

  defp earlier_values(_assigns, _value_fields), do: []

  # The names of the Setup's inputs that take a `{{path}}`, for the `PbSeoFields` hook: the text
  # settings of a form that draws them as its `settings` key map (`form[settings][<key>]`). A
  # form that draws them its own way, as a Lua step's code box, takes none: its values go in
  # through "+ Value from a step".
  defp value_fields(%{kept: %{setup: %{form: form}}}, fields)
       when is_atom(form) and not is_nil(form) do
    case Ash.Resource.Info.attribute(form, :settings) do
      nil -> form |> SetupForm.ask(:value_keys, [], []) |> Enum.map(&"form[#{&1}]")
      _key_map -> Enum.map(fields, fn {_label, key} -> "form[settings][#{key}]" end)
    end
  end

  defp value_fields(_assigns, _fields), do: []

  attr(:uses, :list, required: true)
  attr(:gives, :list, required: true)

  @doc """
  The chips "Uses from earlier steps" and "Gives to later steps", each opening its list of paths in
  place.
  """
  def flows(assigns) do
    ~H"""
    <div class="mb-2 flex flex-wrap gap-1.5" data-testid="step-flows">
      <button
        :for={
          {key, label, list} <- [
            {"uses", gettext("Uses from earlier steps"), @uses},
            {"gives", gettext("Gives to later steps"), @gives}
          ]
        }
        type="button"
        id={"step-flow-#{key}"}
        data-testid={"step-flow-#{key}"}
        aria-controls={"step-flow-#{key}-list"}
        phx-click={
          JS.toggle(to: "#step-flow-#{key}-list")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"})
        }
        aria-expanded="false"
        class="inline-flex h-7 items-center gap-1.5 rounded-full border border-(--pb-border) bg-(--pb-float) px-2.5 text-[11px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle)"
      >
        {label}
        <span class="rounded-full bg-(--pb-subtle) px-1.5 text-[10.5px] text-(--pb-text-3)">
          {length(list)}
        </span>
      </button>
      <ul
        :for={
          {key, list, empty} <- [
            {"uses", @uses, gettext("It reads nothing from earlier steps.")},
            {"gives", @gives, gettext("Its type does not say what it hands on.")}
          ]
        }
        id={"step-flow-#{key}-list"}
        data-testid={"step-flow-#{key}-list"}
        class="m-0 hidden w-full list-none rounded-[10px] bg-(--pb-subtle) p-2.5 text-[11.5px]"
      >
        <li :if={list == []} class="font-medium text-(--pb-text-hint)">{empty}</li>
        <li :for={value <- list} class="flex flex-wrap items-baseline gap-x-2 py-0.5">
          <code class="font-mono text-[11px] text-(--pb-ink)" data-testid="step-flow-path">
            {value.path}
          </code>
          <span :if={value[:kind]} class="text-[10.5px] font-semibold text-(--pb-text-hint)">
            {value.kind}
          </span>
          <span :if={value[:from]} class="text-[10.5px] font-medium text-(--pb-text-3)">
            {gettext("from {$step}", step: value.from)}
          </span>
        </li>
      </ul>
    </div>
    """
  end

  # The chips of a step: those its type draws itself, else Setup, then the rail's own.
  defp chips(step, inspector) do
    own =
      case inspector do
        nil -> [{"setup", gettext("Setup")}]
        module -> module.chips(step)
      end

    own ++
      checks_chip(info(step.type)) ++
      [
        {"guard", gettext("Guard")},
        {"logs", gettext("Logs")},
        {"sandbox", gettext("Sandbox")}
      ]
  end

  # A step a person answers, or one that only steers the run, has no output to check.
  defp checks_chip(%{kind: kind}) when kind not in [:human, :branch],
    do: [{"checks", gettext("Checks")}]

  defp checks_chip(_none), do: []

  defp fails_line(%{kind: kind}) when kind in [:ai, :agent],
    do:
      gettext(
        "A step kept from going on is asked to fix what was found, as often as the site's limits say. Then a person decides."
      )

  defp fails_line(_info),
    do: gettext("A step kept from going on waits for a person, who reads what was found.")

  # The type's own part of the tab (`MishkaAutomationWeb.Builder.StepInspector`), or nil.
  defp inspector(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :inspector, 0) do
      module.inspector()
    else
      _none -> nil
    end
  end

  defp info(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info()
      :error -> nil
    end
  end
end
