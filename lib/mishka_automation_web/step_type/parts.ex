# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Parts do
  @moduledoc """
  The pieces the One step type page (#63) draws, as the design's StepType board draws them: the
  state pill (its risk class, Missing or Turned off), the banner of a missing or turned off type,
  the four numbers, the blocks of its tabs (a facts card, a code card, a table) and its two
  windows (Try its form, a hook's drawer).

  `type_link/1` is the link to the page from a step's type name, for the builder, One workflow and
  One run: `<Parts.type_link key={step.type} />`, its address `MishkaAutomationWeb.Routes.step_type_path/1`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.PlainWords
  alias MishkaAutomation.StepType.Page.Record
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame

  @doc """
  The name of a step's type as a link to its One step type page. With no `inner_block` it shows
  its name in words, the key in the hint; a missing key still opens the page, as a missing step type.
  """
  attr(:key, :string, required: true)
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: "step-type-link")
  slot(:inner_block)

  def type_link(assigns) do
    ~H"""
    <.link
      navigate={Routes.step_type_path(@key)}
      title={@key}
      class={["font-bold text-[#4f4bcc] no-underline hover:underline", @class]}
      data-testid={@testid}
    >
      {if @inner_block != [], do: render_slot(@inner_block), else: PlainWords.step_type(@key)}
    </.link>
    """
  end

  @doc ~s(The state pill: its risk class, "Missing" or "Turned off".)
  attr(:record, Record, required: true)

  def state_pill(assigns) do
    assigns = assign(assigns, :entry, state(assigns.record))

    ~H"""
    <Components.pill entry={@entry} testid="step-type-state" />
    """
  end

  defp state(%Record{missing?: true}),
    do: entry("bg-[#fbeef1]", "text-[#a23a52]", "bg-[#c2410c]", gettext("Missing"))

  defp state(%Record{off?: true}),
    do: entry("bg-[#f2f1ec]", "text-[#5c5a54]", "bg-[#a8a5a0]", gettext("Turned off"))

  defp state(%Record{effect: :none} = record),
    do: entry("bg-[#e9f6ef]", "text-[#177a53]", "bg-[#1f9d6b]", Record.risk(record))

  defp state(%Record{effect: :undoable} = record),
    do: entry("bg-[#eef1fb]", "text-[#3d55b8]", "bg-[#5470d6]", Record.risk(record))

  defp state(%Record{effect: :outside} = record),
    do: entry("bg-[#fdf3dc]", "text-[#8a5a00]", "bg-[#d99a1e]", Record.risk(record))

  defp state(record),
    do: entry("bg-[#fbeef1]", "text-[#a23a52]", "bg-[#d0566f]", Record.risk(record))

  defp entry(bg, fg, dot, label), do: %{bg: bg, fg: fg, dot: dot, label: label}

  @doc """
  The package a step type's key names (`"my_plugin"` of `"my_plugin.fetch"`), whose plugin page
  shows it as not installed; nil for a core key, which has no dot.
  """
  @spec package(String.t()) :: String.t() | nil
  def package(key) do
    case String.split(key, ".", parts: 2) do
      [package, _name] when package != "" -> package
      _core -> nil
    end
  end

  @doc "The banner of a missing or a turned off step type; nothing for one that is on."
  attr(:record, Record, required: true)
  attr(:may_switch, :boolean, default: false)

  def banner(%{record: %Record{missing?: true}} = assigns) do
    ~H"""
    <Components.banner tone={:bad} icon="warn" testid="step-type-missing">
      <b>{gettext("Missing step type: its plugin is not installed")}</b>
      <span :if={(@record.used_by || 0) == 0} class="block font-medium">
        {gettext(
          "No workflow of this site uses it. Nothing crashes: a step of this type shows in rose in the builder and cannot be published."
        )}
      </span>
      <span :if={(@record.used_by || 0) > 0} class="block font-medium">
        {gettext(
          ".input {$count :number}\n.match $count\none {{1 workflow uses it and cannot publish a new version. Nothing crashes: its live version keeps running, and the step shows in rose in the builder.}}\n* {{{$count} workflows use it and cannot publish a new version. Nothing crashes: their live versions keep running, and the step shows in rose in the builder.}}",
          count: @record.used_by || 0
        )}
      </span>
      <:actions :if={package(@record.key)}>
        <Components.action_button
          icon="plug"
          navigate={Routes.plugin_path(package(@record.key))}
          data-testid="step-type-missing-plugin"
        >
          {gettext("Open its plugin")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def banner(%{record: %Record{plugin_off: %{}}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="stop" testid="step-type-plugin-off">
      <b>
        {gettext("Turned off on this site with its plugin, {$plugin}",
          plugin: @record.plugin_off.title
        )}
      </b>
      <span class="block font-medium">
        {gettext(
          "It is hidden in the builder, and a new version with it cannot be published. It is on again as soon as the plugin is."
        )}
      </span>
      <:actions>
        <Components.action_button
          icon="plug"
          navigate={Routes.plugin_path(@record.plugin_off.id)}
          data-testid="step-type-off-plugin"
        >
          {gettext("Open its plugin")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def banner(%{record: %Record{off?: true}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="stop" testid="step-type-off">
      <b>{gettext("Turned off on this site")}</b>
      <span class="block font-medium">
        {gettext(
          "It is hidden in the builder. Workflows that use it keep running, and a new version with it cannot be published."
        )}
      </span>
      <span :if={@record.switch && @record.switch.reason} class="block font-medium">
        {gettext("Why: {$reason}", reason: @record.switch.reason)}
      </span>
      <:actions :if={@may_switch}>
        <Components.action_button
          icon="play"
          phx-click="part"
          phx-value-kind="header_action"
          phx-value-key="turn_on"
          data-testid="step-type-off-turn-on"
        >
          {gettext("Turn it on")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def banner(assigns), do: ~H""

  @doc "The four numbers: used by, runs today, usual time, failed."
  attr(:record, Record, required: true)
  attr(:numbers, :map, required: true)

  def numbers(assigns) do
    ~H"""
    <div
      class={["grid grid-cols-2 gap-3 lg:grid-cols-4", Components.design_text()]}
      data-testid="step-type-numbers"
    >
      <Frame.stat
        compact
        label={gettext("Used by")}
        value={@record.used_by || 0}
        note={
          gettext(".input {$count :number}\n.match $count\none {{workflow}}\n* {{workflows}}",
            count: @record.used_by || 0
          )
        }
        testid="step-type-used-by"
      />
      <Frame.stat
        compact
        label={gettext("Runs today")}
        value={@numbers.runs_today}
        note={
          if @record.missing?,
            do: gettext("it cannot run"),
            else: gettext("steps of this type")
        }
        testid="step-type-runs-today"
      />
      <Frame.stat
        compact
        label={gettext("Usual time")}
        value={usual(@record, @numbers.usual_ms)}
        note={gettext("for one step")}
        testid="step-type-usual"
      />
      <Frame.stat
        compact
        label={gettext("Failed")}
        value={failed(@record, @numbers.failed_share)}
        note={gettext("of its runs this week")}
        testid="step-type-failed"
      />
    </div>
    """
  end

  defp usual(%Record{missing?: true}, _ms), do: gettext("n/a")
  defp usual(_record, nil), do: gettext("n/a")
  defp usual(_record, ms) when ms < 1000, do: gettext("{$ms} ms", ms: ms)
  defp usual(_record, ms), do: gettext("{$s} s", s: Float.round(ms / 1000, 1))

  defp failed(%Record{missing?: true}, _share), do: gettext("n/a")
  defp failed(_record, nil), do: gettext("n/a")
  defp failed(_record, share), do: "#{Float.round(share * 100, 1)}%"

  @doc "A card of rows of a label and a value, the design's facts block."
  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  attr(:rows, :list, required: true, doc: "each `%{label, value, mono}`")
  attr(:testid, :string, default: nil)
  attr(:class, :any, default: nil)
  slot(:extra, doc: "rows after the card's own: the `:fact` parts of other extensions")

  def facts(assigns) do
    ~H"""
    <Components.card
      title={@title}
      sub={@sub}
      testid={@testid}
      class={@class}
      body_class="px-5 pt-3 pb-4"
    >
      <dl class="m-0 flex flex-col">
        <div
          :for={row <- @rows}
          class="flex flex-wrap items-baseline justify-between gap-3 border-b border-[#f0efea] py-2.5 last:border-0"
          data-testid={"fact-#{row.key}"}
        >
          <dt class="text-[12px] font-semibold text-[#6f6d68]">{row.label}</dt>
          <dd class={[
            "m-0 text-right text-[12.5px] font-semibold text-[#17161a]",
            row[:mono] && Components.mono_font()
          ]}>
            {row.value}
          </dd>
        </div>
        {render_slot(@extra)}
      </dl>
    </Components.card>
    """
  end

  @doc "A card holding a few lines of code."
  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  attr(:code, :string, default: nil)
  attr(:none, :string, required: true, doc: "what it says when there is no code")
  attr(:testid, :string, default: nil)
  attr(:class, :any, default: nil)

  def code(assigns) do
    ~H"""
    <Components.card
      title={@title}
      sub={@sub}
      testid={@testid}
      class={@class}
      body_class="px-5 pt-3 pb-5"
    >
      <pre
        :if={@code}
        class={[
          "m-0 overflow-x-auto rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3.5 text-[11.5px] leading-[1.6] text-[#3a382f]",
          Components.mono_font()
        ]}
      >{@code}</pre>
      <p :if={!@code} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">{@none}</p>
    </Components.card>
    """
  end

  @doc "A settings field's cell (`MishkaAutomation.StepTypeField`): its label, a star when needed, and its name in the settings."
  def field_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col gap-0.5" data-testid="step-type-field">
      <span class="truncate text-[12.5px] font-semibold text-[#17161a]">
        {@record.label}<span :if={@record.required} class="ms-0.5 text-[#c8546d]">*</span>
      </span>
      <code class="truncate font-mono text-[11px] text-[#8a877f]">{@record.name}</code>
    </span>
    """
  end

  @doc "A settings field's kind, in words."
  def kind_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-xs font-medium text-[#6f6d68]">{@record.kind}</span>
    """
  end

  @doc "Whether a settings field is needed."
  def needed_cell(record) do
    assigns = %{record: record}

    ~H"""
    <Components.chip>{if @record.required, do: gettext("Yes"), else: gettext("No")}</Components.chip>
    """
  end

  @doc "The value a settings field starts with, or a dash when it starts empty."
  def default_cell(record) do
    assigns = %{record: record}

    ~H"""
    <code :if={@record.default} class="font-mono text-[11.5px] text-[#3a382f]">{@record.default}</code>
    <span :if={!@record.default} class="text-xs font-medium text-[#a8a5a0]">{gettext("Empty")}</span>
    """
  end

  @doc "A settings field's rule or help."
  def rule_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-xs font-medium text-[#6f6d68]">{@record.rule}</span>
    """
  end

  @doc "A hook's cell (`MishkaAutomation.StepTypeHook`): its name and where it comes from."
  def hook_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex min-w-0 flex-col gap-0.5" data-testid="step-type-hook-row">
      <span class={["truncate text-xs font-semibold text-[#17161a]", Components.mono_font()]}>
        {@record.label}
      </span>
      <span class="truncate text-[11px] font-medium text-[#8a877f]">{@record.from}</span>
    </span>
    """
  end

  @doc "When a hook runs, and its order there."
  def hook_runs_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="flex flex-col gap-0.5">
      <span class="text-xs font-semibold text-[#3a382f]">{@record.runs}</span>
      <span class="text-[11px] font-medium text-[#8a877f]">{@record.order}</span>
    </span>
    """
  end

  @doc "What a hook can do to the step."
  def hook_can_cell(record) do
    assigns = %{record: record}

    ~H"""
    <span class="text-xs font-medium text-[#6f6d68]">{@record.can}</span>
    """
  end
end
