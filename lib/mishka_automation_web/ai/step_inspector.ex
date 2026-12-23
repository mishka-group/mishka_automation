# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.StepInspector do
  @moduledoc """
  An AI step in the Builder's Step tab (#266), drawn as the board Editor draws it: the chips
  Prompt, Tools, Skills and Checks, before the rail's Guard, Logs and Sandbox.

    * **Prompt** (`MishkaAutomation.AI.Builder.PromptSetup`): what it asks, who does the work, the
      job or model with its fallback, and what its type adds. The jobs and models of the site are
      read once, when the chip first opens, and not waited for
      (`MishkaAutomation.AI.Builder.Offers`).
      Under a step with outcomes of its own (Sort with a model's labels) a line says how each leads
      to its own group.
    * **Tools** (`MishkaAutomation.AI.Builder.ToolsSetup`): the hub's tools of a Let a model use
      tools step. A step that asks a model once calls none, and says so.
    * **Skills** (`MishkaAutomation.AI.Builder.SkillsSetup`): the skills its model may load. Under
      them stand what the step reads from Knowledge and what it writes there, and the two switches
      that say so (`MishkaAutomation.AI.Builder.NotesSetup`), for a type that holds them. The
      memories they name are read once, when the chip first opens, and not waited for.
    * **Checks**: a sample until checks exist.

  Each is a form of its own that writes only its settings, so one never puts back what another
  changed. The step types name this module in `inspector/0`; an extension's AI step type may too.
  """
  # TODO: read a step's check packs and its findings once checks exist (the Checks chip is a sample)
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomationWeb.Builder.StepInspector

  alias MishkaAutomation.AI.Builder.{NotesSetup, Offers, PromptSetup, SkillsSetup, ToolsSetup}
  alias MishkaAutomation.Builder.{KnowledgeSetup, WorkflowKnowledge}
  alias MishkaAutomation.{Plugins, Shapes, StepType}
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomationWeb.Builder.{Document, Parts, StepRail}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaGervaz.Form.Web.Live
  alias MishkaGervaz.Messages

  @impl MishkaAutomationWeb.Builder.StepInspector
  def chips(step) do
    [
      {"setup", gettext("Prompt")},
      {"tools", gettext("Tools {$count}", count: count(step, "tools"))},
      {"skills", gettext("Skills {$count}", count: count(step, "skills"))},
      {"checks", gettext("Checks")}
    ]
  end

  defp count(%{data: data}, key) do
    settings = Shapes.to_data((data || %{})["settings"] || %{})
    settings[key] |> List.wrap() |> length()
  end

  @doc "Whether a settings module is an agent's: it holds the tools its model may call."
  @spec agent?(module() | nil) :: boolean()
  def agent?(nil), do: false
  def agent?(module), do: module |> struct() |> Map.has_key?(:tools)

  @doc "Whether a step of a settings module may read notes before it asks and keep its answer after."
  @spec notes?(module() | nil) :: boolean()
  def notes?(nil), do: false
  def notes?(module), do: module |> struct() |> Map.has_key?(:notes)

  @impl Phoenix.LiveComponent
  def mount(socket),
    do: {:ok, assign(socket, offers: nil, memories: nil, adding?: false, opened: nil)}

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    new_socket =
      socket
      |> left_skills(assigns)
      |> assign(assigns)
      |> offers()
      |> memories()
      |> saved_said()

    {:ok, new_socket}
  end

  # The list "+ Skill" opened stays asked for until the Skills are left: a save that ends before the
  # rail turned to them sends this one more update of the Prompt.
  defp left_skills(%{assigns: %{chip: "skills"}} = socket, %{chip: chip}) when chip != "skills",
    do: assign(socket, :adding?, false)

  defp left_skills(socket, _assigns), do: socket

  defp offers(
         %{assigns: %{chip: "setup", offers: nil, kept: %{setup: %{site_id: site}}}} = socket
       ) do
    %{session: session, step: %{id: step_id}, current_user: actor} = socket.assigns
    workflow_id = session.resource_id

    socket
    |> assign(:offers, :reading)
    |> Messages.start_async(:offers, fn ->
      site
      |> Offers.read()
      |> Map.put(:usual, SpendPage.usual(workflow_id, step_id, site, actor))
    end)
  end

  defp offers(socket), do: socket

  defp memories(%{assigns: %{chip: "skills", memories: nil, kept: %{setup: setup}}} = socket) do
    person = Map.take(setup, [:site_id, :actor])

    case notes?(setup.settings_module) do
      true ->
        socket
        |> assign(:memories, :reading)
        |> Messages.start_async(:memories, fn -> KnowledgeSetup.choices(person) end)

      false ->
        socket
    end
  end

  defp memories(socket), do: socket

  # A number the draft holds and the step refuses is said under its box as the Prompt form opens, as
  # it was when it was typed (`PromptSetup.changed/2`); the draft is left as it is.
  defp saved_said(%{assigns: %{chip: "setup", offers: %{}} = assigns} = socket) do
    id = form_id("step-setup", assigns)
    %{settings: settings, settings_module: module} = assigns.kept.setup

    with true <- assigns.opened != id,
         {:error, _refused} <- settings |> Shapes.to_data() |> module.builder(),
         do: settings |> PromptSetup.saved_numbers() |> put_numbers(id)

    assign(socket, :opened, id)
  end

  defp saved_said(socket), do: assign(socket, :opened, nil)

  defp put_numbers(numbers, _id) when numbers == %{}, do: :ok
  defp put_numbers(numbers, id), do: Live.put_values(id, numbers)

  @impl Phoenix.LiveComponent
  def handle_async(:offers, {:ok, offers}, socket),
    do: {:noreply, socket |> assign(:offers, offers) |> saved_said()}

  def handle_async(:offers, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :offers, :failed)}

  def handle_async(:memories, {:ok, memories}, socket),
    do: {:noreply, assign(socket, :memories, memories)}

  def handle_async(:memories, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :memories, :failed)}

  @impl Phoenix.LiveComponent
  def handle_event("again", _params, socket),
    do: {:noreply, socket |> assign(:offers, nil) |> offers()}

  def handle_event("again_memories", _params, socket),
    do: {:noreply, socket |> assign(:memories, nil) |> memories()}

  def handle_event("add_skill", _params, socket) do
    StepRail.open_chip(socket.assigns.rail, "skills")
    {:noreply, assign(socket, :adding?, true)}
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div
      id={@id}
      class={["px-4", @chip in ~w(setup tools skills checks) && "py-3"]}
      data-testid="ai-step-inspector"
    >
      <.prompt :if={@chip == "setup"} {assigns} />
      <.tools :if={@chip == "tools"} {assigns} />
      <.skills :if={@chip == "skills"} {assigns} />
      <.checks :if={@chip == "checks"} />
    </div>
    """
  end

  # The words of the values before the step go into the prompt at its caret, by the builder's
  # `PbSeoFields` hook, as on the rail's own Setup.
  defp prompt(assigns) do
    ~H"""
    <div
      id={@id <> "-prompt"}
      data-testid="step-setup"
      phx-hook="PbSeoFields"
      data-seo-fields="form[prompt] form[question]"
    >
      <p class="m-0 mb-2.5 text-[11.5px] font-medium text-(--pb-text-hint)">{@info.summary}</p>
      <div :if={@offers == :reading} data-testid="ai-setup-loading" aria-busy="true">
        <span class="mb-3 block h-28 animate-pulse rounded-[11px] bg-(--pb-subtle)"></span>
        <span
          :for={_field <- 1..3}
          class="mb-3 block h-10 animate-pulse rounded-[11px] bg-(--pb-subtle)"
        ></span>
      </div>
      <p
        :if={@offers == :failed}
        role="alert"
        class="m-0 rounded-[11px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) p-3 text-[12px] font-semibold text-(--pb-danger)"
        data-testid="ai-setup-failed"
      >
        {gettext("The jobs and models of this site could not be read.")}
        <button
          type="button"
          phx-click="again"
          phx-target={@myself}
          class="border-0 bg-transparent p-0 font-bold text-(--pb-focus) underline"
        >
          {gettext("Try again")}
        </button>
      </p>
      <Parts.base
        :if={is_map(@offers)}
        form={form_id("step-setup", assigns)}
        defaults={@kept.setup}
        mark={@kept.mark}
      />
      <.live_component
        :if={is_map(@offers)}
        module={MishkaGervaz.Form.Web.Live}
        id={form_id("step-setup", assigns)}
        resource={PromptSetup}
        current_user={@current_user}
        submit={:external}
        defaults={
          Map.merge(@kept.setup, %{
            offers: @offers,
            notes: notes(@values),
            rail: "#" <> @rail,
            inspector: "#" <> @id
          })
        }
      />
      <p
        :if={line = leads(@step, @session.document)}
        class="m-0 mt-2.5 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-step-leads"
      >
        {line}
      </p>
      <div class="mt-3">
        <StepRail.value_chips :if={is_nil(@kept.setup.looked)} values={@values} />
        <StepRail.flows uses={@uses} gives={@gives} />
      </div>
    </div>
    """
  end

  # The hits the steps before this one hand on, for the step that answers from them.
  defp notes(values) do
    for %{path: path, from: from, kind: "[…]"} <- values,
        String.ends_with?(path, ".output.hits"),
        do: {from, "{{" <> path <> "}}"}
  end

  # How a step whose outcomes are its own (Sort with a model's labels) leads on: a group's pipes
  # follow its last step, so its labels go nowhere from the middle of one.
  defp leads(%{id: id, type: type, container: group, data: data}, document) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         [_label | _rest] <- StepType.own_outcomes(module, (data || %{})["settings"]) do
      case Document.last_step(document, group) do
        %{id: ^id} ->
          gettext(
            "Each label can lead to its own group: draw a pipe from this group to the next one, and pick the label in the menu that opens on it."
          )

        _other ->
          gettext(
            "The labels lead on from the last step of a group. Make this step the last one to give each label its own pipe."
          )
      end
    else
      _none -> nil
    end
  end

  defp tools(assigns) do
    assigns = assign(assigns, :agent?, agent?(assigns.kept.setup.settings_module))

    ~H"""
    <div data-testid="ai-step-tools" class="flex flex-col gap-2">
      <p
        :if={not @agent?}
        class="m-0 text-[12px] font-medium text-(--pb-text-hint)"
        data-testid="ai-step-no-tools"
      >
        {gettext("This step asks a model once. It calls no tools. An Agent step does.")}
      </p>
      <Parts.base
        :if={@agent?}
        form={form_id("step-tools", assigns)}
        defaults={@kept.setup}
        mark={@kept.mark}
      />
      <.live_component
        :if={@agent?}
        module={MishkaGervaz.Form.Web.Live}
        id={form_id("step-tools", assigns)}
        resource={ToolsSetup}
        current_user={@current_user}
        submit={:external}
        defaults={defaults(assigns, ToolsSetup)}
      />
      <.more to={Routes.library_path()} id="ai-all-tools">
        {gettext("All tools and their defaults")}
      </.more>
    </div>
    """
  end

  defp skills(assigns) do
    assigns =
      assign(assigns,
        notes?: notes?(assigns.kept.setup.settings_module),
        lines: knowledge_lines(assigns)
      )

    ~H"""
    <div data-testid="ai-step-skills" class="flex flex-col gap-2">
      <Parts.base form={form_id("step-skills", assigns)} defaults={@kept.setup} mark={@kept.mark} />
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={form_id("step-skills", assigns)}
        resource={SkillsSetup}
        current_user={@current_user}
        submit={:external}
        defaults={defaults(assigns, SkillsSetup)}
      />
      <StepRail.knowledge :if={@lines} lines={@lines} />
      <span
        :if={@notes? and @memories == :reading}
        class="block h-24 animate-pulse rounded-[12px] bg-(--pb-subtle)"
        aria-busy="true"
        data-testid="ai-notes-loading"
      ></span>
      <p
        :if={@memories == :failed}
        role="alert"
        class="m-0 rounded-[11px] border border-(--pb-danger-line) bg-(--pb-danger-soft-6) p-3 text-[12px] font-semibold text-(--pb-danger)"
        data-testid="ai-notes-failed"
      >
        {gettext("The memories of this site could not be read.")}
        <button
          type="button"
          phx-click="again_memories"
          phx-target={@myself}
          class="border-0 bg-transparent p-0 font-bold text-(--pb-focus) underline"
        >
          {gettext("Try again")}
        </button>
      </p>
      <div :if={is_list(@memories)} data-testid="ai-step-notes">
        <Parts.base form={form_id("step-notes", assigns)} defaults={@kept.setup} mark={@kept.mark} />
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={form_id("step-notes", assigns)}
          resource={NotesSetup}
          current_user={@current_user}
          submit={:external}
          defaults={assigns |> defaults(NotesSetup) |> Map.put(:memories, @memories)}
        />
      </div>
      <.more to={Routes.library_path() <> "#skills"} id="ai-all-skills">
        {gettext("All skills")}
      </.more>
    </div>
    """
  end

  # A step's two switches name what it reads and writes; the side that is off says what is left: an
  # agent's tools may read or keep notes, a step that asks once is handed only what its prompt says.
  # Nothing is said until the names of the memories are here.
  defp knowledge_lines(%{memories: memories, step: step} = assigns) do
    settings = Shapes.to_data((step.data || %{})["settings"] || %{})

    off =
      if agent?(assigns.kept.setup.settings_module),
        do: gettext("Only through its tools"),
        else: gettext("Nothing")

    lines =
      StepRail.knowledge_lines(
        %{type: step.type, data: %{"settings" => settings}},
        WorkflowKnowledge.of(assigns.session.document),
        (is_list(memories) && memories) || []
      )

    case {lines, memories} do
      {nil, _memories} ->
        {off, off}

      {_lines, reading} when reading in [nil, :reading, :failed] ->
        nil

      {{reads, writes}, _memories} ->
        {on_or(settings["notes"], reads, off), on_or(settings["keep"], writes, off)}
    end
  end

  defp on_or(%{"on" => true}, words, _off), do: words
  defp on_or(_off, _words, off), do: off

  defp checks(assigns) do
    assigns =
      assign(assigns,
        profiles: [gettext("Light"), gettext("Standard"), gettext("Strict")],
        checks: [
          {gettext("Links resolve"), gettext("Every link in the draft answers")},
          {gettext("Grammar and spelling"), gettext("With the site word list")},
          {gettext("Rubric judge"), gettext("A model other than the writer")}
        ]
      )

    ~H"""
    <div data-testid="ai-step-checks" class="flex flex-col gap-[9px]">
      <div class="flex items-start justify-between gap-2">
        <p class="m-0 text-[12px] font-medium text-(--pb-text-hint)">
          {gettext("A step is done when its checks pass, not when the model says so.")}
        </p>
        <Components.sample_chip
          title={gettext("A sample: no check runs on a step yet.")}
          testid="ai-checks-sample"
        />
      </div>
      <div class="flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]">
        <button
          :for={{label, index} <- Enum.with_index(@profiles)}
          type="button"
          disabled
          class={[
            "h-7 min-w-0 flex-1 cursor-not-allowed rounded-[7px] border-0 text-[11.5px] font-bold",
            (index == 1 && "bg-(--pb-float) text-(--pb-ink) shadow-sm") ||
              "bg-transparent text-(--pb-text-hint)"
          ]}
        >
          {label}
        </button>
      </div>
      <div
        :for={{name, line} <- @checks}
        class="flex items-center gap-2.5 rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5"
      >
        <span class="size-2 flex-none rounded-full bg-(--pb-text-muted)" aria-hidden="true"></span>
        <div class="min-w-0">
          <div class="text-[12.5px] font-bold text-(--pb-ink)">{name}</div>
          <div class="text-[11.5px] font-medium text-(--pb-text-hint)">{line}</div>
        </div>
      </div>
    </div>
    """
  end

  attr(:to, :string, required: true)
  attr(:id, :string, required: true)
  slot(:inner_block, required: true)

  defp more(assigns) do
    ~H"""
    <.link
      navigate={@to}
      id={@id}
      class="inline-flex h-8 items-center self-start rounded-[9px] border border-(--pb-focus-line-5) bg-(--pb-focus-soft) px-3 text-[11.5px] font-bold text-(--pb-focus) no-underline"
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp defaults(%{kept: %{setup: setup}} = assigns, form) do
    setup.settings
    |> Shapes.to_data()
    |> form.values()
    |> Map.merge(%{level: assigns.level, adding?: assigns.adding?})
    |> then(&Map.merge(setup, &1))
  end

  defp form_id(prefix, %{step: step, kept: %{setup: setup, round: round}}),
    do: StepRail.form_id(prefix, step.id, setup.looked, round)
end
