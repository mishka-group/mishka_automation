# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Parts do
  @moduledoc """
  How One workflow (#56) draws what is its own, as the design's #Workflow board draws it: the
  buttons of each state, the six banners, the draft's to-do list, the "Run now" window and the
  publish drawer. What it says comes from `MishkaAutomationWeb.Workflow.Page`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{Publishing, PublishNote, WhatChanged}
  alias MishkaAutomation.Engine.Errors
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomation.Workflow.Page.PublishForm
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.Builder.Parts, as: BuilderParts
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design
  alias MishkaAutomationWeb.Needs
  alias MishkaAutomationWeb.Pickers
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaAutomationWeb.Run.Words, as: RunWords
  alias MishkaAutomationWeb.StepType.Parts, as: StepTypeParts
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaAutomationWeb.Workflow.{Actions, Page, StepChecks, Uses}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{RecordPage, Windows}
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  @run_window "workflow-run-window"
  @publish_drawer "workflow-publish-drawer"
  @step_drawer "workflow-step-drawer"
  @version_drawer "workflow-version-drawer"
  @lower_window "workflow-lower-window"
  @ask_window "workflow-ask-window"

  @doc "The id of the \"Run now\" window."
  @spec run_window_id() :: String.t()
  def run_window_id, do: @run_window

  @doc "The id of the drawer of a lane's step."
  @spec step_drawer_id() :: String.t()
  def step_drawer_id, do: @step_drawer

  @doc "The id of the drawer of a version."
  @spec version_drawer_id() :: String.t()
  def version_drawer_id, do: @version_drawer

  @doc "The id of the \"Lower the level\" window."
  @spec lower_window_id() :: String.t()
  def lower_window_id, do: @lower_window

  @doc "The id of the \"Ask to go up\" window."
  @spec ask_window_id() :: String.t()
  def ask_window_id, do: @ask_window

  @doc "The id of the publish drawer."
  @spec publish_drawer_id() :: String.t()
  def publish_drawer_id, do: @publish_drawer

  @rose "border-[#f0d5dc]"
  @b2 "mk-b2 inline-flex h-9 cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"
  @title "text-[15px] font-semibold text-[#17161a]"

  ## The buttons of each state

  @doc """
  The buttons right of the title (#56): Run now and Pause for a workflow that runs, Turn on again
  for a paused one, Open the builder and Publish for a draft, else Edit in the builder, with Publish
  while it has changes that are not live; an archived one has only Restore, which on a phone is in its
  banner alone (`banner/1`), as Turn on again is. `may` says what the person's role lets them do (`:run`, `:edit`,
  `:publish`); with a `refusal` (`MishkaAutomationWeb.Workflow.Actions.start_refusal/2`) Run now
  cannot be pressed and says why.
  """
  attr(:workflow, :map, required: true)
  attr(:may, :map, required: true)
  attr(:refusal, :string, default: nil)

  def actions(%{workflow: %{state: :archived}} = assigns) do
    ~H"""
    <Components.action_button
      :if={@may.publish}
      variant={:primary}
      icon="refresh"
      phx-click="restore"
      class={Components.wide_only()}
      data-testid="workflow-restore"
    >
      {gettext("Restore")}
    </Components.action_button>
    """
  end

  def actions(assigns) do
    assigns = assign(assigns, :publish?, assigns.may.publish and publishable?(assigns.workflow))

    ~H"""
    <Components.action_button
      :if={@may.run and @workflow.shown_state not in [:draft, :paused]}
      icon="play"
      phx-click="run_now"
      disabled={@refusal != nil}
      title={@refusal}
      class={Components.wide_only()}
      data-testid="workflow-run-now"
    >
      {gettext("Run now")}
    </Components.action_button>
    <Components.action_button
      :if={@may.publish and @workflow.shown_state not in [:draft, :paused]}
      icon="pause"
      phx-click="pause"
      class={Components.wide_only()}
      data-testid="workflow-pause"
    >
      {gettext("Pause")}
    </Components.action_button>
    <Components.action_button
      :if={@may.publish and @workflow.shown_state == :paused}
      icon="play"
      phx-click="resume"
      class={Components.wide_only()}
      data-testid="workflow-resume"
    >
      {gettext("Turn on again")}
    </Components.action_button>
    <%= if @workflow.shown_state == :draft do %>
      <Components.action_button
        :if={@may.edit}
        href={Routes.builder_path(@workflow.id)}
        class={Components.wide_only()}
        data-testid="workflow-open-builder"
      >
        {gettext("Open the builder")}
      </Components.action_button>
    <% else %>
      <Components.action_button
        :if={@may.edit}
        variant={if @publish?, do: :secondary, else: :primary}
        icon="edit"
        href={Routes.builder_path(@workflow.id)}
        class={Components.wide_only()}
        data-testid="workflow-edit"
      >
        {gettext("Edit in the builder")}
      </Components.action_button>
    <% end %>
    <Components.action_button
      :if={@publish?}
      variant={:primary}
      icon="upload"
      phx-click="publish"
      data-testid="workflow-publish"
    >
      {Page.publish_label(@workflow)}
    </Components.action_button>
    """
  end

  @doc "Whether `workflow` has something to publish: it is a draft, or its draft is not what is live."
  @spec publishable?(map()) :: boolean()
  def publishable?(workflow),
    do: workflow.shown_state == :draft or WorkflowParts.unpublished?(workflow)

  ## On a phone

  @doc """
  One workflow's tabs. Up to 640px wide they are the three of a phone (board "Mobile"): "The lane"
  and "Facts", the two halves of Overview (`?view=facts` for the second), and "Runs"; every other
  tab waits under "More", which carries the name of the one that is open. Wider, they are the
  core's own row, and Overview shows both halves. `tabs`, `tab` and `guard` are those of
  `MishkaCmsCoreWeb.Live.Admin.RecordPage.tabs/1`.
  """
  attr(:tabs, :list, required: true)
  attr(:tab, :string, default: nil)
  attr(:view, :string, default: nil, doc: "`facts`: the half of Overview a phone shows")
  attr(:guard, :boolean, default: false)

  def tabs(assigns) do
    {first, rest} = Enum.split_with(assigns.tabs, &(&1.key in ["overview", "runs"]))

    assigns =
      assign(assigns,
        first: Enum.flat_map(first, &phone_tab/1),
        shown:
          if(assigns.tab == "overview" and assigns.view == "facts",
            do: "facts",
            else: assigns.tab
          ),
        rest: rest,
        open: Enum.find(rest, &(&1.key == assigns.tab))
      )

    ~H"""
    <div class="max-[640px]:hidden">
      <RecordPage.tabs tabs={@tabs} tab={@tab} guard={@guard} />
    </div>
    <div class="hidden items-center gap-2 max-[640px]:flex" data-testid="workflow-phone-tabs">
      <div class="min-w-0 flex-auto [&_nav]:flex-nowrap [&_[role=tab]]:min-h-11 [&_nav]:[scrollbar-width:none]">
        <RecordPage.tabs tabs={@first} tab={@shown} guard={@guard} testid="phone-tabs" />
      </div>
      <div
        :if={@rest != []}
        class="flex-none [&_[role=menuitem]]:min-h-11 [&_[role=menuitem]]:py-3"
      >
        <RecordPage.more id="workflow-phone-more" label={(@open && @open.label) || gettext("More")}>
          <button
            :for={tab <- @rest}
            type="button"
            role="menuitem"
            aria-current={tab.key == @tab && "page"}
            phx-click={open_tab(tab.patch, @guard)}
            data-testid={"phone-tab-#{tab.key}"}
          >
            {tab.label}
            <span :if={tab.count not in [nil, 0]} class="ml-1 text-[#6f6d68]">
              {Localized.number(tab.count)}
            </span>
          </button>
        </RecordPage.more>
      </div>
    </div>
    """
  end

  defp phone_tab(%{key: "overview", patch: patch} = tab) do
    [
      %{tab | label: gettext("The lane")},
      %{tab | key: "facts", label: gettext("Facts"), patch: patch <> "&view=facts"}
    ]
  end

  defp phone_tab(tab), do: [tab]

  # A typed form on the open tab is asked about first, as on the core's row.
  defp open_tab(patch, true), do: "change_tab" |> JS.push(value: %{to: patch}) |> close_more()
  defp open_tab(patch, false), do: patch |> JS.patch() |> close_more()

  defp close_more(js),
    do: JS.set_attribute(js, {"hidden", "hidden"}, to: "#workflow-phone-more-menu")

  @doc """
  One workflow's status box on a phone (board "Mobile"): its state, its level and what it does
  now, the line the Workflows list shows. Wider than 640px the head says the same.
  """
  attr(:workflow, :map, required: true)
  attr(:user, :map, default: nil)

  def phone_status(assigns) do
    assigns =
      assign(assigns, :look, Page.look(assigns.workflow))

    ~H"""
    <div
      class="hidden items-center gap-2.5 rounded-2xl border border-[#ecebe6] bg-white px-3.5 py-3 max-[640px]:flex"
      data-testid="workflow-phone-status"
    >
      <span class={["h-2.5 w-2.5 flex-none rounded-full", @look.dot]}></span>
      <span class="min-w-0 flex-auto">
        <span class="block text-[13px] font-extrabold text-[#17161a]">
          {@look.label} · {gettext("Level {$level}", level: @workflow.level)}
        </span>
        <span class="block truncate text-xs font-medium text-[#6f6d68]">
          {WorkflowParts.latest_line(@workflow, @user)}
        </span>
      </span>
    </div>
    """
  end

  @doc """
  The big actions at the bottom of One workflow on a phone, over the bar for the thumb: Run now
  and Pause (or Turn on again), each opening its window as a full-screen sheet. Wider than 640px
  they sit in the head.
  """
  attr(:workflow, :map, required: true)
  attr(:may, :map, required: true)
  attr(:refusal, :string, default: nil)

  def phone_actions(assigns) do
    state = assigns.workflow.shown_state
    may = assigns.may
    live? = assigns.workflow.state != :archived and state not in [:draft, :paused]

    assigns =
      assign(assigns,
        run?: may.run and live?,
        pause?: may.publish and live?,
        resume?: may.publish and state == :paused and assigns.workflow.state != :archived
      )

    ~H"""
    <div
      :if={@run? or @pause? or @resume?}
      class="hidden h-[64px] max-[640px]:block"
      aria-hidden="true"
    >
    </div>
    <div
      :if={@run? or @pause? or @resume?}
      class="fixed inset-x-0 bottom-[66px] z-[44] hidden gap-2.5 border-t border-[#ecebe6] bg-white px-3 py-2.5 max-[640px]:flex"
      data-testid="workflow-phone-actions"
    >
      <button
        :if={@run?}
        type="button"
        phx-click="run_now"
        disabled={@refusal != nil}
        class="flex h-11 flex-1 cursor-pointer items-center justify-center gap-2 rounded-xl border-0 bg-[#17161a] text-[13px] font-extrabold text-white disabled:cursor-not-allowed disabled:opacity-60"
        data-testid="workflow-phone-run-now"
      >
        <Components.glyph name="play" size={15} />
        {gettext("Run now")}
      </button>
      <button
        :if={@pause?}
        type="button"
        phx-click="pause"
        class="flex h-11 flex-1 cursor-pointer items-center justify-center gap-2 rounded-xl border border-[#ecebe6] bg-white text-[13px] font-extrabold text-[#3a382f]"
        data-testid="workflow-phone-pause"
      >
        <Components.glyph name="pause" size={15} />
        {gettext("Pause")}
      </button>
      <button
        :if={@resume?}
        type="button"
        phx-click="resume"
        class="flex h-11 flex-1 cursor-pointer items-center justify-center gap-2 rounded-xl border-0 bg-[#17161a] text-[13px] font-extrabold text-white"
        data-testid="workflow-phone-resume"
      >
        <Components.glyph name="play" size={15} />
        {gettext("Turn on again")}
      </button>
    </div>
    """
  end

  ## The banner of its state

  @doc "The one banner of the workflow's state (#56), which stays when the tab changes."
  attr(:banner, :map, required: true)
  attr(:workflow, :map, required: true)
  attr(:may, :map, required: true)

  def banner(%{banner: %{kind: :failing}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-4"
      data-testid="workflow-banner"
      data-kind="failing"
    >
      <div class="flex flex-wrap items-start gap-3">
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbe3e8] text-[#a23a52]">
          <Components.glyph name="warn" size={17} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
          <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
            {@banner.text}
          </div>
        </div>
        <div class="flex flex-wrap gap-2">
          <.link
            navigate={RunPage.path(@banner.run.id, %{"step" => @banner.run.current_step_id})}
            class={[@b2, @rose]}
            data-testid="workflow-open-failed-run"
          >
            {gettext("Open the failed run")}
          </.link>
          <.link
            :if={@banner[:connection]}
            navigate={
              MishkaAutomationWeb.Routes.connection_path(@banner.connection,
                site: true,
                from: "workflow:" <> @banner.run.workflow_id
              )
            }
            class={[@b2, @rose]}
            data-testid="workflow-open-connection"
          >
            {gettext("Open the connection")}
          </.link>
          <button
            :if={@may.run}
            type="button"
            phx-click="run_again"
            class={[@b2, @rose]}
            data-testid="workflow-run-again"
          >
            {gettext("Run it again")}
          </button>
        </div>
      </div>
      <div
        class={[Components.dark_block_class(), "mt-3 rounded-xl px-[13px] py-[11px]"]}
        data-testid="workflow-error"
      >
        <div class="text-[10.5px] font-bold text-[#f08aa0]">
          {@banner.error || gettext("The step reported an error")}
        </div>
        <pre
          :if={@banner[:detail]}
          class={[
            "m-0 mt-1.5 max-h-[220px] overflow-auto whitespace-pre-wrap break-words text-[11.5px] leading-[1.6] text-[#e8e6f0]",
            Components.mono_font()
          ]}
          data-testid="workflow-error-detail"
        >{@banner.detail}</pre>
        <div
          :if={!@banner[:detail]}
          class={["mt-1.5 text-[11px] text-[#bdbab3]", Components.mono_font()]}
        >
          {gettext("No details were kept.")}
        </div>
      </div>
    </section>
    """
  end

  def banner(%{banner: %{kind: :waiting}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind="waiting"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbf0e3] text-[#8a5a00]">
        <Components.glyph name="user" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
      </div>
      <span
        :if={@banner.until}
        class={[
          "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]",
          Components.mono_font()
        ]}
        data-testid="workflow-card-left"
      >
        {gettext("{$left} left", left: MishkaAutomationWeb.Decisions.Parts.left(@banner.until))}
      </span>
      <Components.action_button
        :if={@banner.card}
        variant={:primary}
        navigate={Routes.decisions_path(@banner.card.id)}
        data-testid="workflow-answer-card"
      >
        {gettext("Answer the card")}
      </Components.action_button>
      <Components.action_button
        :if={!@banner.card}
        navigate={Routes.runs_path(workflow: @workflow.id, state: "waiting")}
        data-testid="workflow-asking-runs"
      >
        {gettext("Show the runs that wait")}
      </Components.action_button>
    </section>
    """
  end

  def banner(%{banner: %{kind: :running}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#dcdaf7] bg-[#faf9ff] px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind="running"
    >
      <span class="mk-pulse-i flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#eeedfb] text-[#4f4bcc]">
        <Components.glyph name="pulse" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-2 h-1.5 overflow-hidden rounded bg-[#e4e2f7]">
          <div
            class="mk-stripes h-full rounded bg-[#6d69e6] transition-[width] duration-900"
            style={"width: #{max(@banner.percent, 4)}%"}
            data-testid="workflow-progress"
          >
          </div>
        </div>
      </div>
      <.link
        navigate={RunPage.path(@banner.run.id, %{"follow" => "newest"})}
        class={[@b2, "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"]}
        data-testid="workflow-follow-run"
      >
        {gettext("Follow the run")}
      </.link>
    </section>
    """
  end

  def banner(%{banner: %{kind: :held}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#ecebe6] bg-white px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind="held"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#f4f3ef] text-[#6f6d68]">
        <Components.glyph name="clock" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
      </div>
      <Components.action_button
        navigate={RunPage.path(@banner.run.id, %{})}
        data-testid="workflow-held-run"
      >
        {gettext("Open the run")}
      </Components.action_button>
    </section>
    """
  end

  def banner(%{banner: %{kind: kind}} = assigns)
      when kind in [:healthy, :last_run, :warned, :stopped] do
    assigns = styled(assigns)

    ~H"""
    <section
      class={[
        "flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-3",
        calm_class(@banner.kind)
      ]}
      data-testid="workflow-banner"
      data-kind={@banner.kind}
    >
      <Components.dot tone={calm_tone(@banner.kind)} live />
      <span class="flex-auto text-[13px] font-semibold text-[#17161a]">{@banner.title}</span>
      <span class="text-xs font-medium text-[#6f6d68]">{@banner.text}</span>
    </section>
    """
  end

  def banner(%{banner: %{kind: kind}} = assigns) when kind in [:paused, :archived] do
    {icon, event, verb} = rests(kind)
    assigns = assigns |> styled() |> assign(icon: icon, event: event, verb: verb)

    ~H"""
    <section
      class="flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f7f6f3] px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind={@banner.kind}
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#eceae4] text-[#5c5a54]">
        <Components.glyph name={@icon} size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
      </div>
      <button
        :if={@may.publish}
        type="button"
        phx-click={@event}
        class={[@b2, "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"]}
        data-testid={"workflow-banner-#{@event}"}
      >
        {@verb}
      </button>
    </section>
    """
  end

  def banner(%{banner: %{kind: :skipping}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind="skipping"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fdf3dc] text-[#8a5a00]">
        <Components.glyph name="pause" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
      </div>
      <.link
        :if={@banner[:connection]}
        navigate={
          MishkaAutomationWeb.Routes.connection_path(@banner.connection,
            site: true,
            from: "workflow:" <> @workflow.id
          )
        }
        class={[@b2, "border-[#f0e1b8] bg-[#fdf3dc] text-[#8a5a00]"]}
        data-testid="workflow-open-connection"
      >
        {gettext("Open the connection")}
      </.link>
    </section>
    """
  end

  def banner(%{banner: %{kind: :unreadable}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0dcd8] bg-[#fdf6f4] px-[18px] py-3.5"
      data-testid="workflow-banner"
      data-kind="unreadable"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbe9e5] text-[#a5321f]">
        <Components.glyph name="pause" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
      </div>
    </section>
    """
  end

  def banner(%{banner: %{kind: :draft}} = assigns) do
    assigns = styled(assigns)

    ~H"""
    <section
      class="rounded-2xl border border-dashed border-[#cfcdc6] bg-white px-[18px] py-4"
      data-testid="workflow-banner"
      data-kind="draft"
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="edit" size={17} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={[@title_class, Components.space_font()]}>{@banner.title}</div>
          <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">{@banner.text}</div>
        </div>
        <span
          class="inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#f2f1ec] px-[11px] py-1 text-[10.5px] font-bold text-[#5c5a54]"
          data-testid="workflow-to-do-count"
        >
          {@banner.count}
        </span>
      </div>
      <.to_do items={@banner.items} workflow={@workflow} may={@may} />
    </section>
    """
  end

  def banner(assigns), do: ~H""

  defp calm_class(:warned), do: "border-[#f0e1b8] bg-[#fffdf6]"
  defp calm_class(kind) when kind in [:last_run, :stopped], do: "border-[#e4e2dc] bg-[#f7f6f3]"
  defp calm_class(:healthy), do: "border-[#cfe9dc] bg-[#f3f8f4]"

  # The mark of a workflow that rests, and the event and the words of the button that brings it back.
  defp rests(:paused), do: {"pause", "resume", gettext("Turn on again")}
  defp rests(:archived), do: {"inbox", "restore", gettext("Restore")}

  defp calm_tone(:warned), do: :warn
  defp calm_tone(kind) when kind in [:last_run, :stopped], do: :mute
  defp calm_tone(:healthy), do: :ok

  defp styled(assigns), do: assign(assigns, b2: @b2, rose: @rose, title_class: @title)

  @doc "A draft's to-do list, in two columns: a round mark, the item, and its button when open."
  attr(:items, :list, required: true)
  attr(:workflow, :map, required: true)
  attr(:may, :map, required: true)

  def to_do(assigns) do
    ~H"""
    <ul
      class="m-0 mt-3 grid list-none grid-cols-1 gap-2 p-0 sm:grid-cols-2"
      data-testid="workflow-to-do"
    >
      <li
        :for={item <- @items}
        class="flex items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px]"
        data-testid={"workflow-to-do-#{item.key}"}
        data-done={to_string(item.done)}
      >
        <span class={[
          "flex h-5 w-5 flex-none items-center justify-center rounded-full text-white",
          item.done && "bg-[#1f9d6b]",
          !item.done && "bg-[#d6d3cb]"
        ]}>
          <Components.glyph :if={item.done} name="check" size={12} stroke="2.4" />
        </span>
        <span class={[
          "min-w-0 flex-auto text-[12.5px] font-semibold",
          item.done && "text-[#6f6d68]",
          !item.done && "text-[#17161a]"
        ]}>
          {Gettext.dgettext(MishkaCmsCore.Gettext, "default", item.label)}
          <.to_do_why item={item} />
        </span>
        <.to_do_action :if={!item.done} item={item} workflow={@workflow} may={@may} />
      </li>
    </ul>
    """
  end

  attr(:item, :map, required: true)
  attr(:workflow, :map, required: true)
  attr(:may, :map, required: true)

  defp to_do_action(%{item: %{action: "builder"}} = assigns) do
    ~H"""
    <Components.action_button
      :if={@may.edit}
      href={Routes.builder_path(@workflow.id)}
      class={Components.wide_only()}
      data-testid={"workflow-to-do-#{@item.key}-action"}
    >
      {gettext("Open the builder")}
    </Components.action_button>
    """
  end

  defp to_do_action(%{item: %{action: "try"}} = assigns) do
    ~H"""
    <Components.action_button
      :if={@may.run}
      phx-click="try"
      data-testid={"workflow-to-do-#{@item.key}-action"}
    >
      {gettext("Try it")}
    </Components.action_button>
    """
  end

  defp to_do_action(%{item: %{action: "go", href: "/" <> _path, verb: verb}} = assigns)
       when is_binary(verb) do
    ~H"""
    <Components.action_button
      navigate={@item.href}
      class={
        String.starts_with?(@item.href, Routes.builder_path(@workflow.id)) && Components.wide_only()
      }
      data-testid={"workflow-to-do-#{@item.key}-action"}
    >
      {Gettext.dgettext(MishkaCmsCore.Gettext, "default", @item.verb)}
    </Components.action_button>
    """
  end

  defp to_do_action(assigns), do: ~H""

  attr(:item, :map, required: true)

  # Why an open item is open, under its label.
  defp to_do_why(assigns) do
    ~H"""
    <span
      :if={!@item.done && Map.get(@item, :detail) not in [nil, ""]}
      class="mt-0.5 block text-[11.5px] leading-[1.45] font-medium break-words text-[#6f6d68]"
      data-testid={"workflow-to-do-#{@item.key}-why"}
    >
      {@item.detail}
      <.link
        :if={is_binary(Map.get(@item, :see_href)) and is_binary(@item.see_verb)}
        navigate={@item.see_href}
        class="font-bold whitespace-nowrap text-[#4f4bcc] no-underline hover:underline"
        data-testid={"workflow-to-do-#{@item.key}-see"}
      >
        {Gettext.dgettext(MishkaCmsCore.Gettext, "default", @item.see_verb)}
      </.link>
    </span>
    """
  end

  ## The "Run now" window

  @doc """
  Why the person may not start the workflow for real
  (`MishkaAutomationWeb.Workflow.Actions.start_refusal/2`), under the head of its page and over a
  "Run now" form; nothing when they may.
  """
  attr(:refusal, :string, default: nil)

  def start_refusal(assigns) do
    ~H"""
    <p
      :if={@refusal}
      class="m-0 mb-3 rounded-[10px] border border-[#e8c674] bg-[#fdf8ec] px-3 py-2 text-[12px] font-semibold text-[#8a5a00] [overflow-wrap:anywhere]"
      data-testid="run-refused"
    >
      {@refusal}
    </p>
    """
  end

  @doc """
  Over a "Run now" form, that the run will wait, and for what
  (`MishkaAutomationWeb.Workflow.Actions.needs_note/1`); nothing when nothing it needs is missing.
  """
  attr(:workflow, :map, required: true)

  def needs_note(assigns) do
    assigns = assign(assigns, :note, Actions.needs_note(assigns.workflow))

    ~H"""
    <p
      :if={@note}
      class="m-0 mb-3 rounded-[10px] border border-[#e8c674] bg-[#fdf8ec] px-3 py-2 text-[12px] font-semibold text-[#8a5a00] [overflow-wrap:anywhere]"
      data-testid="run-needs-note"
    >
      {@note}
    </p>
    """
  end

  @doc """
  The banner of a workflow whose starts, or a run of it, wait for a tool that is off or another thing
  (`MishkaAutomationWeb.Needs`), over the banner of its state: how many wait and for what, who made it
  so and why, what happens next, and the buttons to the tool and to the runs that wait.
  """
  attr(:workflow, :map, required: true)
  attr(:said, :list, required: true)

  def needs_banner(assigns) do
    assigns =
      assigns
      |> styled()
      |> assign(
        line: Needs.line(assigns.workflow),
        older: Needs.older(assigns.workflow),
        failed: Page.last_failure(assigns.workflow),
        waiting: (assigns.workflow.needing_starts || 0) + (assigns.workflow.needing_runs || 0)
      )

    ~H"""
    <section
      :if={@said != []}
      class="mk-in flex flex-wrap items-start gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="workflow-needs"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbf0e3] text-[#8a5a00]">
        <Components.glyph name="pause" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div
          class={[@title_class, Components.space_font(), "[overflow-wrap:anywhere]"]}
          data-testid="workflow-needs-title"
        >
          {@line}
        </div>
        <div class="text-[#5c5a54]">
          <Needs.story said={@said} site_id={@workflow.site_id} what?={length(@said) > 1} />
          <p class="m-0 mt-1 text-[12.5px] font-medium" data-testid="workflow-needs-then">
            {@older || Needs.then(@workflow)}
          </p>
          <p
            :if={@failed}
            class="m-0 mt-1 text-[12.5px] font-medium [overflow-wrap:anywhere]"
            data-testid="workflow-needs-failed"
          >
            {gettext("The last run that ended, {$number}, failed: {$why}",
              number: RunWords.number(@failed),
              why: Errors.readable(@failed.error) || gettext("the step reported an error")
            )}
          </p>
        </div>
      </div>
      <div class="flex flex-wrap gap-2">
        <Needs.open said={@said} />
        <Components.action_button
          :if={@waiting > 0}
          navigate={Needs.waiting_path(@workflow.id)}
          data-testid="workflow-needs-runs"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{Show the one that waits}}\n* {{Show the {$count} that wait}}",
            count: @waiting
          )}
        </Components.action_button>
        <Components.action_button
          :if={@failed}
          navigate={RunPage.path(@failed.id, %{"step" => @failed.current_step_id})}
          data-testid="workflow-open-failed-run"
        >
          {gettext("Open the failed run")}
        </Components.action_button>
      </div>
    </section>
    """
  end

  @doc """
  Over a "Run now" form, that the run's model calls cost money, and which steps make them
  (`MishkaAutomationWeb.Workflow.Actions.models_note/1`); nothing for a workflow that asks no model.
  """
  attr(:workflow, :map, required: true)

  def models_note(assigns) do
    assigns = assign(assigns, :note, Actions.models_note(assigns.workflow))

    ~H"""
    <p
      :if={@note}
      class="m-0 mb-3 rounded-[10px] border border-[#e8c674] bg-[#fdf8ec] px-3 py-2 text-[12px] font-semibold text-[#8a5a00]"
      data-testid="run-models"
    >
      {@note}
    </p>
    """
  end

  @doc """
  What a person reads over a "Run now" form before they press: while Automation is off for the site
  only that (`MishkaAutomationWeb.Workflow.Actions.off_note/2`), since nothing starts then, a sandbox
  run included; else, for a paused workflow, that it starts nothing, with "Turn it on" (`run_resume`)
  for `user` if they may publish it; else why they may not start it, what the run will wait for and
  which steps cost money.
  """
  attr(:workflow, :map, required: true)
  attr(:user, :map, required: true)
  attr(:off, :string, default: nil)
  attr(:refusal, :string, default: nil)

  def run_notes(%{off: nil, workflow: %{state: :paused}} = assigns) do
    assigns =
      assign(assigns, :may?, WorkflowParts.may?(assigns.workflow, assigns.user, :publisher))

    ~H"""
    <div
      class="m-0 mb-3 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-[10px] border border-[#e8c674] bg-[#fdf8ec] px-3 py-2 text-[12px] font-semibold text-[#8a5a00]"
      role="status"
      data-testid="run-paused"
    >
      <span class="min-w-0 flex-[1_1_200px]">{paused_words()}</span>
      <button
        :if={@may?}
        type="button"
        phx-click="run_resume"
        class="cursor-pointer rounded-[8px] border border-[#e8c674] bg-white px-2.5 py-1 text-[12px] font-bold text-[#8a5a00] hover:bg-[#fdf3da]"
        data-testid="run-resume"
      >
        {gettext("Turn it on")}
      </button>
    </div>
    """
  end

  def run_notes(%{off: nil} = assigns) do
    ~H"""
    <.start_refusal refusal={@refusal} />
    <.needs_note workflow={@workflow} />
    <.models_note workflow={@workflow} />
    """
  end

  def run_notes(assigns) do
    ~H"""
    <p
      class="m-0 mb-3 rounded-[10px] border border-[#e8c674] bg-[#fdf8ec] px-3 py-2 text-[12px] font-semibold text-[#8a5a00] [overflow-wrap:anywhere]"
      role="status"
      data-testid="run-off-note"
    >
      {@off}
    </p>
    """
  end

  defp paused_words, do: gettext("A paused workflow starts nothing. Turn it on first.")

  @doc """
  The button that starts the run of the form `form`; pale, and not to be pressed, while Automation
  is `off` or `workflow` is paused, a sandbox run included.
  """
  attr(:form, :string, required: true)
  attr(:workflow, :map, required: true)
  attr(:off, :string, default: nil)

  def run_start(assigns) do
    assigns = assign(assigns, :why, held_why(assigns.off, assigns.workflow))

    ~H"""
    <button
      type="submit"
      form={@form}
      disabled={@why != nil}
      title={@why}
      data-testid="run-start"
      class={[
        "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95 disabled:cursor-not-allowed disabled:opacity-60 disabled:shadow-none",
        Tailwind.working_class()
      ]}
    >
      <Tailwind.working label={gettext("Starting…")}>
        {gettext("Start the run")}
      </Tailwind.working>
    </button>
    """
  end

  defp held_why(nil, %{state: :paused}), do: paused_words()
  defp held_why(off, _workflow), do: off

  @doc """
  The "Run now" window (#56): the run form of `MishkaAutomation.Run` (its input, the sandbox and
  why), opened with the sandbox on for a draft and from "Try it", with the values of the run shown
  (`input`) from "Run it again", then with what to set up before a
  sandbox try over it (`MishkaAutomationWeb.Workflow.Actions.ready/2`), and the level's note under
  it.
  """
  attr(:workflow, :map, default: nil)
  attr(:sandbox, :boolean, default: false)
  attr(:input, :map, default: %{}, doc: "an earlier run's input, to fill the boxes with")
  attr(:off, :string, default: nil)
  attr(:refusal, :string, default: nil)
  attr(:form_id, :string, required: true)
  attr(:user, :map, required: true)

  def run_window(assigns) do
    assigns = assign(assigns, :run_window, @run_window)

    ~H"""
    <UIAdapter.window
      id={@run_window}
      icon="play"
      title={@workflow && gettext("Run \"{$name}\" now", name: @workflow.name)}
      sub={gettext("It starts by hand, as you, with the input below.")}
      request_close={Windows.ask_close(@run_window)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <div :if={@workflow}>
        <MishkaAutomationWeb.Builder.Parts.sandbox_lines
          :if={@sandbox or @workflow.state == :draft}
          lines={Actions.ready(@workflow)}
        />
        <.run_notes workflow={@workflow} user={@user} off={@off} refusal={@refusal} />
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={MishkaAutomation.Run}
          current_user={@user}
          submit={:external}
          notify_dirty
          defaults={Actions.run_defaults(@workflow, @sandbox, @input)}
        />
      </div>
      <:footer>
        <p
          :if={@workflow}
          class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]"
          data-testid="run-note"
        >
          {Actions.run_note(@workflow.level)}
        </p>
        <span class="flex-auto"></span>
        <button
          type="button"
          phx-click={Windows.ask_close(@run_window)}
          data-testid="run-cancel"
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <.run_start
          :if={@workflow}
          form={@form_id <> "-form"}
          workflow={@workflow}
          off={@off}
        />
      </:footer>
    </UIAdapter.window>
    """
  end

  ## The publish drawer

  @doc """
  The publish drawer (#56): every to-do item, done or still open; while one is open only Close,
  and when all are done "Publish version <n>". What is open and never stops a publish
  (`MishkaAutomationWeb.Workflow.Page.advice/1`: eval cases, checks, a budget) stands under them, a
  line each with the way to it. Once all are done it asks what changed, as the builder's window does
  (`MishkaAutomation.Workflow.Page.PublishForm`), for who wants to say it; the form is drawn when the
  drawer opens, so the page reads nothing for it. For a workflow that is live it lists what changed since, and each open
  item has its own button, since the page of a live one draws no to-do list.
  """
  attr(:workflow, :map, required: true)
  attr(:user, :map, required: true)
  attr(:may, :map, required: true)
  attr(:ready?, :boolean, default: true)
  attr(:note?, :boolean, default: false, doc: "Once it was opened: only then is the note asked.")

  attr(:given, :map,
    default: %{},
    doc: "The note and who is told, of a publish that was refused."
  )

  attr(:round, :integer, default: 0)

  def publish_drawer(assigns) do
    form_id = "workflow-publish-form-#{assigns.round}"
    items = assigns.workflow.to_do || []
    open = Enum.count(items, &(not &1.done))
    live? = WorkflowParts.unpublished?(assigns.workflow)

    assigns =
      assign(assigns,
        items: items,
        open: open,
        live?: live?,
        said: publish_said(assigns.workflow, open),
        changes: if(live?, do: Publishing.changes(assigns.workflow), else: []),
        advice:
          if(live?, do: [], else: assigns.workflow |> Page.advice() |> Enum.reject(& &1.done)),
        id: @publish_drawer,
        form_id: form_id,
        writer: PublishNote.Writer.writer(assigns.workflow, form_id, assigns.user)
      )

    ~H"""
    <Windows.drawer
      id={@id}
      title={gettext("Before \"{$name}\" can be published", name: @workflow.name)}
      sub={
        if @open == 0,
          do: gettext("Everything is ready"),
          else:
            gettext("{$open} of {$total} things are still open", open: @open, total: length(@items))
      }
      icon="upload"
      ui={UIAdapter}
    >
      <section :if={@changes != []} class="mb-4" data-testid="publish-changes">
        <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
          {gettext("Since v{$n}", n: @workflow.live_version.number)}
        </h3>
        <ul class="m-0 mt-1.5 flex list-none flex-col gap-1 p-0">
          <li
            :for={change <- @changes}
            class="text-[12.5px] font-semibold text-[#17161a] [overflow-wrap:anywhere]"
          >
            {BuilderParts.change_line(change)}
          </li>
        </ul>
      </section>
      <ul class="m-0 flex list-none flex-col gap-2 p-0" data-testid="publish-items">
        <li
          :for={item <- @items}
          class="flex items-center justify-between gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
          data-testid={"publish-item-#{item.key}"}
        >
          <span class="min-w-0 text-[12.5px] font-semibold text-[#17161a]">
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", item.label)}
            <.to_do_why item={item} />
          </span>
          <.to_do_action :if={@live? and not item.done} item={item} workflow={@workflow} may={@may} />
          <Components.pill entry={
            if item.done,
              do: %{
                bg: "bg-[#e9f6ef]",
                fg: "text-[#177a53]",
                dot: "bg-[#1f9d6b]",
                label: gettext("Done")
              },
              else: %{
                bg: "bg-[#fdf3dc]",
                fg: "text-[#8a5a00]",
                dot: "bg-[#e0a23a]",
                label: gettext("Still open")
              }
          } />
        </li>
      </ul>
      <p
        class="mt-4 mb-0 text-[12.5px] font-medium leading-[1.5] text-[#5c5a54]"
        data-testid="publish-note"
      >
        {@said}
      </p>
      <section :if={@advice != []} class="mt-4" data-testid="publish-advice">
        <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
          {gettext("Still open, and it can go live without them")}
        </h3>
        <ul class="m-0 mt-2 flex list-none flex-col gap-1.5 p-0">
          <li
            :for={item <- @advice}
            class="flex items-center justify-between gap-3 text-[12.5px] font-semibold text-[#17161a]"
            data-testid={"publish-advice-#{item.key}"}
          >
            <span class="min-w-0">{item.label}</span>
            <.link
              navigate={item.href}
              class="flex-none font-bold text-[#4f4bcc] no-underline hover:underline"
              data-testid={"publish-advice-#{item.key}-open"}
            >
              {item.verb}
            </.link>
          </li>
        </ul>
      </section>
      <div :if={@open == 0} class="mt-3">
        <.live_component
          module={MishkaAutomationWeb.Evals.PublishCheck}
          id={"workflow-publish-check-#{@round}"}
          workflow_id={@workflow.id}
          current_user={@user}
          on_choice={fn choice -> send(self(), {:publish_choice, choice}) end}
        />
      </div>
      <div :if={@open == 0 and @note?} class="mt-4" data-testid="publish-asked">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={PublishForm}
          current_user={@user}
          submit={:external}
          notify_dirty
          defaults={Map.put(@given, :writer, @writer)}
        />
      </div>
      <:actions>
        <Components.action_button phx-click={Windows.ask_close(@id)} data-testid="publish-close">
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          :if={@open == 0}
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          disabled={!@ready?}
          data-testid="publish-go"
        >
          {Page.publish_label(@workflow)}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  # What a publish does to a draft, to a live one and to a paused one, or what keeps it.
  defp publish_said(%{live_version: %{}, state: :paused} = workflow, 0),
    do:
      gettext("Publishing makes version {$n} live. The workflow stays paused.",
        n: Page.next_version(workflow)
      )

  defp publish_said(%{live_version: %{number: live}} = workflow, 0),
    do:
      gettext(
        "Publishing makes version {$n} live: new runs use it, and a run that goes on now finishes on v{$live}.",
        n: Page.next_version(workflow),
        live: live
      )

  defp publish_said(workflow, 0),
    do:
      gettext("Publishing makes version {$n} live. Its triggers start to fire.",
        n: Page.next_version(workflow)
      )

  defp publish_said(%{live_version: %{number: live}}, _open),
    do: gettext("Finish the open things first. Until then v{$n} stays live.", n: live)

  defp publish_said(_workflow, _open),
    do:
      gettext(
        "Finish the open things from the box on its page. A workflow without a first try or someone who answers its cards cannot go live."
      )

  ## A step of the lane

  @doc """
  The drawer of a step of the lane (#56): what it is and does, its type (a link to One step type),
  its checks, its last 20 records and, on the step that failed, why.
  """
  attr(:workflow, :map, required: true)
  attr(:step, :string, default: nil)
  attr(:numbers, :map, default: nil)

  def step_drawer(assigns) do
    lane = Page.lane(assigns.workflow)
    step = Enum.find(lane, &(&1.id == assigns.step))
    checks = step && Enum.find(StepChecks.rows(assigns.workflow), &(&1.id == step.id))
    assigns = assign(assigns, id: @step_drawer, lane: lane, it: step, checks: checks)

    ~H"""
    <Windows.drawer
      id={@id}
      title={(@it && @it.name) || gettext("A step")}
      sub={
        @it &&
          step_place(@it, @lane)
      }
      icon={(@it && Design.step_kind(@it.kind).icon) || "flow"}
      ui={UIAdapter}
    >
      <div :if={@it} class="flex flex-col gap-4" data-testid="step-drawer">
        <div class="flex flex-wrap gap-1.5">
          <Components.chip testid="step-drawer-state">
            {Page.lane_word(@it)}
          </Components.chip>
          <Components.chip :if={@it.note}>{@it.note}</Components.chip>
        </div>
        <section>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("What it does")}</h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]" data-testid="step-drawer-does">
            {Page.step_summary(@it.type)}
          </p>
          <pre
            :if={Uses.prompt(@it)}
            class={[
              Components.dark_block_class(),
              "mt-2 mb-0 whitespace-pre-wrap rounded-xl px-3 py-2.5 text-[11.5px] leading-[1.6] text-[#e8e6f0]",
              Components.mono_font()
            ]}
            data-testid="step-drawer-prompt"
          >{Uses.prompt(@it)}</pre>
          <StepTypeParts.type_link
            :if={@it.type}
            key={@it.type}
            class={["mt-1.5 inline-block text-[12px]", Components.mono_font()]}
            testid="step-drawer-type"
          />
        </section>
        <section :if={@checks} data-testid="step-drawer-checks">
          <h3 class="m-0 mb-2 text-[12px] font-bold text-[#6f6d68]">{gettext("Its checks")}</h3>
          <Components.drawer_list items={@checks.checks} />
          <p class="mt-1.5 mb-0 text-xs font-medium text-[#6f6d68]">
            {gettext("When one fails: {$fail}.", fail: @checks.fail)}
          </p>
          <.link
            :if={Features.on?(:checks)}
            navigate={Routes.findings_path(@workflow.id)}
            class="mt-1.5 inline-block text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid="step-drawer-findings"
          >
            {gettext("Open Checks and learning")}
          </.link>
        </section>
        <section data-testid="step-drawer-numbers">
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
            {gettext("Last 20 runs of this step")}
          </h3>
          <dl class="m-0 mt-2 grid grid-cols-2 gap-2">
            <div class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2">
              <dt class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Usual time")}</dt>
              <dd class="m-0 mt-0.5 text-[14px] font-semibold">{Page.ms(@numbers["usual_ms"])}</dd>
            </div>
            <div class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2">
              <dt class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Finished well")}</dt>
              <dd class="m-0 mt-0.5 text-[14px] font-semibold" data-testid="step-drawer-well">
                {Page.share(@numbers)}
              </dd>
            </div>
            <div
              class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2"
              data-testid="step-drawer-cost-share"
            >
              <dt class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Share of the cost")}</dt>
              <dd class="m-0 mt-0.5 text-[14px] font-semibold">
                {cost_share(@numbers)}
              </dd>
            </div>
            <div class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2">
              <dt class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Tried again")}</dt>
              <dd class="m-0 mt-0.5 text-[14px] font-semibold">
                {Localized.number((@numbers && @numbers["again"]) || 0)}
              </dd>
            </div>
          </dl>
        </section>
        <section :if={@it.state in [:fail, :stopped] and (@it.state == :fail or @it.error)}>
          <h3 class={[
            "m-0 text-[12px] font-bold",
            if(@it.state == :fail, do: "text-[#a23a52]", else: "text-[#5c5a54]")
          ]}>
            {if @it.state == :fail, do: gettext("Why it failed"), else: gettext("Why it stopped")}
          </h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]" data-testid="step-drawer-error">
            {@it.error || gettext("The step reported an error")}
          </p>
        </section>
      </div>
      <:actions>
        <Components.action_button phx-click={Windows.ask_close(@id)} data-testid="step-drawer-close">
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          :if={@it}
          variant={:primary}
          why={WorkflowParts.rests(@workflow)}
          href={Routes.builder_path(@workflow.id, step: @it.id)}
          class={Components.wide_only()}
          data-testid="step-drawer-builder"
        >
          {gettext("Open this step in the builder")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  # The check of a loop is drawn in the lane and is no step a person made, so it has no number.
  defp step_place(%{number: nil, kind: kind}, _lane), do: Design.step_kind(kind).label

  defp step_place(%{number: number, kind: kind}, lane) do
    gettext("Step {$i} of {$n} · {$kind}",
      i: number,
      n: Page.step_count(lane),
      kind: Design.step_kind(kind).label
    )
  end

  ## A version

  @doc """
  The drawer of a version (#56), or of the draft: who published it and when, its note, what it changed,
  and how it differs from the live one ("This is the live version." for that one), each part by its name
  and each field with its value there and here.
  """
  attr(:workflow, :map, required: true)
  attr(:open, :map, default: nil)

  def version_drawer(assigns) do
    assigns = assign(assigns, :id, @version_drawer)

    ~H"""
    <Windows.drawer
      id={@id}
      title={version_title(@open, @workflow)}
      sub={version_sub(@open)}
      icon="history"
      ui={UIAdapter}
    >
      <div :if={@open} class="flex flex-col gap-4" data-testid="version-drawer">
        <section :if={@open.version}>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("Change note")}</h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">
            {@open.version.note || gettext("No note was written.")}
          </p>
        </section>
        <section :if={@open.changes}>
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("What changed")}</h3>
          <div class="mt-1.5">
            <MishkaAutomationWeb.Workflow.Tabs.Versions.chips changes={@open.changes} />
          </div>
        </section>
        <section :if={kept(@open)} data-testid="version-drawer-evals">
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
            {gettext("What its examples said")}
          </h3>
          <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">
            {version_counts(kept(@open))}
          </p>
          <p
            :for={why <- kept(@open)["why"] || []}
            class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f] [overflow-wrap:anywhere]"
          >
            {why}
          </p>
          <ul
            :if={kept(@open)["worst"]}
            class="mt-1.5 mb-0 flex list-none flex-col gap-1.5 p-0"
          >
            <li
              :for={one <- kept(@open)["worst"]}
              class="text-[12.5px] text-[#3a382f] [overflow-wrap:anywhere]"
              data-testid="version-drawer-worst"
            >
              <b class="font-bold text-[#17161a]">{one["name"]}</b>
              <span class="block">{one["said"]}</span>
            </li>
          </ul>
          <Components.drawer_note
            :if={kept(@open)["anyway"]}
            tone={:warn}
            testid="version-drawer-anyway"
          >
            {gettext("It went live anyway: {$reason}", reason: kept(@open)["anyway"])}
          </Components.drawer_note>
        </section>
        <section data-testid="version-drawer-live">
          <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">
            {gettext("Compared with the live version")}
          </h3>
          <p
            :if={@open.against_live == :live}
            class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]"
          >
            {gettext("This is the live version.")}
          </p>
          <p :if={is_nil(@open.against_live)} class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">
            {gettext("Nothing is live yet.")}
          </p>
          <div :if={is_list(@open.against_live)} class="mt-1.5">
            <.told
              changes={@open.against_live}
              before={gettext("Live")}
              now={version_word(@open)}
            />
            <p :if={@open.against_live == []} class="m-0 text-[13px] font-medium text-[#3a382f]">
              {gettext("The same as the live version.")}
            </p>
          </div>
        </section>
      </div>
      <:actions>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          data-testid="version-drawer-close"
        >
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          why={WorkflowParts.rests(@workflow)}
          href={Routes.builder_path(@workflow.id)}
          class={Components.wide_only()}
          data-testid="version-drawer-builder"
        >
          {gettext("Open in the builder")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  attr(:changes, :list, required: true, doc: "`MishkaAutomation.Builder.WhatChanged.told/1`")
  attr(:before, :string, required: true, doc: "What the earlier one is called.")
  attr(:now, :string, required: true, doc: "What the later one is called.")

  @doc """
  What differs between two versions, part by part, each changed field with its value on both and the
  words that differ marked. In the version's drawer, and in the builder's Compare two versions, whose
  colours it takes there.
  """
  def told(assigns) do
    ~H"""
    <ul class="m-0 flex list-none flex-col gap-2 p-0">
      <li
        :for={change <- @changes}
        class="rounded-xl border border-[var(--pb-border,#ecebe6)] bg-[var(--pb-float,#fff)] px-3 py-2.5"
        data-testid="version-change"
        data-kind={change.kind}
      >
        <p class="m-0 text-[13px] font-bold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]">
          {WhatChanged.title(change)}
        </p>
        <div
          :for={field <- change.fields}
          class="mt-2 text-[12.5px] font-medium text-[var(--pb-text-2,#3a382f)]"
          data-testid="version-change-field"
        >
          <span class="block text-[11.5px] font-bold text-[var(--pb-text-hint,#6f6d68)]">{field.label}</span>
          <span :if={field.hidden?} class="block">
            {gettext("It changed. A secret is never shown.")}
          </span>
          <dl
            :if={not field.hidden?}
            class="m-0 mt-0.5 grid grid-cols-[auto_minmax(0,1fr)] gap-x-2 gap-y-0.5"
          >
            <dt class="text-[11.5px] text-[var(--pb-text-hint,#6f6d68)]">{@before}</dt>
            <dd class="m-0 whitespace-pre-wrap [overflow-wrap:anywhere]" phx-no-format><span :for={{changed?, text} <- pieces(field.before, field.now)} class={changed? && "rounded bg-[var(--pb-danger-soft,#fbeef1)]"} data-changed={changed?}>{text}</span></dd>
            <dt class="text-[11.5px] text-[var(--pb-text-hint,#6f6d68)]">{@now}</dt>
            <dd class="m-0 whitespace-pre-wrap font-bold [overflow-wrap:anywhere]" phx-no-format><span :for={{changed?, text} <- pieces(field.now, field.before)} class={changed? && "rounded bg-[var(--pb-success-soft,#e9f6ef)]"} data-changed={changed?}>{text}</span></dd>
          </dl>
        </div>
      </li>
    </ul>
    """
  end

  # `text` in pieces, each with whether `other` has no such words there. Two that share no word are
  # another text, with no piece of it to point at.
  defp pieces(nil, _other), do: [{false, gettext("nothing")}]
  defp pieces(text, nil), do: [{false, text}]

  defp pieces(text, other) do
    pieces =
      for {how, words} <- List.myers_difference(words(other), words(text)),
          how != :del,
          do: {how == :ins, Enum.join(words)}

    case Enum.any?(pieces, fn {changed?, piece} -> not changed? and String.trim(piece) != "" end) do
      true -> pieces
      false -> [{false, text}]
    end
  end

  defp words(text), do: String.split(text, ~r/\s+/u, include_captures: true)

  defp version_word(%{version: %{number: number}}), do: "v#{number}"
  defp version_word(_draft), do: gettext("Draft")

  # What its examples said before it was published; nil for the draft and for one nothing was asked of.
  defp kept(%{version: %{evals: %{} = kept}}), do: kept
  defp kept(_none), do: nil

  defp version_counts(%{"cases" => _cases} = kept) do
    case kept["worse"] do
      worse when worse in [nil, 0] ->
        gettext("{$counts}.", counts: MishkaAutomationWeb.Evals.Words.passed(kept))

      worse ->
        gettext("{$counts}, {$worse} got worse.",
          counts: MishkaAutomationWeb.Evals.Words.passed(kept),
          worse: worse
        )
    end
  end

  defp version_counts(_not_tried), do: gettext("They were not asked.")

  # The percent of its runs' cost; a step whose calls have no known price has no share to say.
  defp cost_share(%{"cost_share" => share}) when is_integer(share) and share > 0, do: "#{share}%"
  defp cost_share(%{"unpriced" => calls}) when calls > 0, do: Words.none()
  defp cost_share(_none), do: "0%"

  defp version_title(%{version: %{number: n}}, workflow),
    do: gettext("v{$n} of \"{$name}\"", n: n, name: workflow.name)

  defp version_title(%{version: nil}, workflow),
    do: gettext("The draft of \"{$name}\"", name: workflow.name)

  defp version_title(_open, _workflow), do: gettext("A version")

  defp version_sub(%{version: %{} = version}),
    do:
      "#{MishkaAutomationWeb.Templates.WorkflowParts.published_by_name(version)} · #{MishkaAutomationWeb.Templates.WorkflowParts.ago(version.published_at)}"

  defp version_sub(_open), do: nil

  ## Lower the level

  @doc """
  What "Lower the level" (`MishkaAutomation.Workflow.Page.LowerForm`) opens with for `workflow`
  (its `id` and `level`): one level below by default, and each level below as a choice. The
  Trust tab's window and the builder's Level drawer open it the same.
  """
  @spec lower_defaults(%{id: String.t(), level: 1..4}) :: map()
  def lower_defaults(%{id: id, level: level}) do
    %{
      workflow_id: id,
      level: to_string(max(level - 1, 1)),
      levels: for(n <- 1..max(level - 1, 1), do: {gettext("Level {$n}", n: n), to_string(n)})
    }
  end

  defp lower_words(workflow) do
    rule = Trust.rule_of(workflow)

    gettext(
      ".input {$row :number}\n.match $row\none {{It takes effect at once. To go up again it needs {$runs} runs at the lower level, the last one good.}}\n* {{It takes effect at once. To go up again it needs {$runs} runs at the lower level, the last {$row} in a row good.}}",
      runs: rule.runs,
      row: rule.in_a_row
    )
  end

  @doc "\"Lower the level of …\" (#56): the new level, one below the current by default, and why."
  attr(:workflow, :map, required: true)
  attr(:form_id, :string, required: true)
  attr(:user, :map, required: true)

  def lower_window(assigns) do
    assigns = assign(assigns, id: @lower_window, defaults: lower_defaults(assigns.workflow))

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="shield"
      title={gettext("Lower the level of \"{$name}\"", name: @workflow.name)}
      sub={lower_words(@workflow)}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={MishkaAutomation.Workflow.Page.LowerForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto"></span>
        <button
          type="button"
          phx-click={Windows.ask_close(@id)}
          data-testid="lower-cancel"
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="lower-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Lowering…")}>
            {gettext("Lower the level")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc """
  What "Ask to raise …" opens with: the workflow, and the people who may raise it
  to the next level (`MishkaAutomation.Workflow.Trust.raisers/3`), "Alex Brandt · site owner" first,
  then "Mina Park · may raise to level 3", the first chosen, each named as `viewer` reads them
  (`MishkaAutomationWeb.Pickers.names_for/2`). Read once, when the window opens.
  """
  @spec ask_defaults(map(), map()) :: map()
  def ask_defaults(%{id: id, site_id: site_id} = workflow, viewer) do
    raisers =
      Trust.raisers(site_id, workflow.project_id, workflow.level + 1)

    names = Pickers.names_for(raisers, viewer)
    people = for person <- raisers, do: {raiser_label(person, names[person.id]), person.id}

    %{workflow_id: id, to_id: people |> List.first({nil, nil}) |> elem(1), people: people}
  end

  # A master the reader may not name reads as "A master" alone.
  defp raiser_label(%{site_id: nil}, name) do
    case name == MishkaAutomation.People.a_master() do
      true -> name
      false -> gettext("{$name} · master", name: name)
    end
  end

  defp raiser_label(%{__metadata__: %{raise_to: to}}, name) when to < 4,
    do: gettext("{$name} · may raise to level {$n}", name: name, n: to)

  defp raiser_label(person, name) do
    case Trust.raiser?(person) do
      true -> gettext("{$name} · site owner", name: name)
      false -> gettext("{$name} · may raise to level 4", name: name)
    end
  end

  @doc """
  "Ask to raise … to level n" (#56): the evidence that goes with the request, why it should get
  more freedom, and the person asked. `defaults` is `ask_defaults/1`, read when it opened.
  """
  attr(:workflow, :map, required: true)
  attr(:defaults, :map, required: true)
  attr(:evidence, :map, required: true)
  attr(:form_id, :string, required: true)
  attr(:user, :map, required: true)

  def ask_window(assigns) do
    assigns = assign(assigns, :id, @ask_window)

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="shield"
      title={
        gettext("Ask to raise \"{$name}\" to level {$n}",
          name: @workflow.name,
          n: @workflow.level + 1
        )
      }
      sub={gettext("A person who may raise levels decides. Its run numbers go with the request.")}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <p
        class="m-0 mb-3.5 rounded-xl border border-[#cfe9dc] bg-[#f3f8f4] px-3 py-2.5 text-[12.5px] font-semibold leading-[1.55] text-[#177a53]"
        data-testid="ask-evidence"
      >
        {@evidence.text}
      </p>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={MishkaAutomation.Workflow.Page.AskForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto"></span>
        <button
          type="button"
          phx-click={Windows.ask_close(@id)}
          data-testid="ask-cancel"
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="ask-send"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Sending…")}>
            {gettext("Send the request")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
