# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.EvalRuns do
  @moduledoc """
  The Runs tab of an eval suite (#69, #242), the template of `MishkaAutomation.EvalRun`'s
  `:eval_runs` table: one line a run with when and why it ran, its model (words alone when it
  had none), its result against its bar, its time and its cost. A line opens the run's drawer on
  the page (`eval_run`); a run that starts slides in at the top.

  ## Test ids

  `eval-runs`, `eval-run` (with `data-state`, `data-passed`), `eval-runs-skeleton`,
  `eval-runs-empty`, `eval-runs-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Evals
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :eval_runs

  @impl true
  def label, do: gettext("Runs")

  @impl true
  def icon, do: "hero-play"

  @impl true
  def description, do: gettext("An eval suite's runs, newest first")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="eval-runs">
      <div class="grid grid-cols-[110px_minmax(0,1.3fr)_minmax(0,1fr)_minmax(0,1fr)_70px_60px] gap-3 border-b border-[#ecebe6] px-2 pb-2 text-[10.5px] font-bold text-[#6f6d68] max-[760px]:hidden">
        <span>{gettext("When")}</span>
        <span>{gettext("Why it ran")}</span>
        <span>{gettext("Model")}</span>
        <span>{gettext("Result")}</span>
        <span>{gettext("Time")}</span>
        <span>{gettext("Cost")}</span>
      </div>
      <div :if={@loading?} class="mk-late flex flex-col gap-1 pt-2" data-testid="eval-runs-skeleton">
        <span :for={_ <- 1..4} class="mk-skel h-10 rounded-lg"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="mt-2 flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e1dfd8] px-3 py-[22px] text-center"
        data-testid="eval-runs-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="play" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("It has not run yet")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("Run it once. After that it runs by itself when something it tests changes.")}
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="eval-runs-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    run = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(run))
      |> assign(:kept, Words.kept(run))
      |> assign(:tone, Design.tone(Words.tone(run)))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={JS.push("eval_run", value: %{id: @record.id})}
      class={[
        "mk-row grid w-full cursor-pointer grid-cols-[110px_minmax(0,1.3fr)_minmax(0,1fr)_minmax(0,1fr)_70px_60px] items-center gap-3 border-0 border-b border-[#f2f1ec] bg-transparent px-2 py-2.5 text-left font-[inherit] text-[12px] max-[760px]:grid-cols-2 max-[760px]:gap-1",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="eval-run"
      data-state={@record.state}
      data-passed={to_string(@record.passed)}
      data-kept={@kept && "true"}
    >
      <span class={["text-[11.5px] text-[#3a382f]", Components.mono_font()]}>
        {SiteClock.text(@record.inserted_at, "%-d %b %H:%M")}
      </span>
      <span class="truncate font-semibold text-[#3a382f]">
        {Evals.why(@record.subject, @record.why)}
        <span :if={@record.by} class="font-medium text-[#6f6d68]">· {name(@record.by)}</span>
      </span>
      <span class={["truncate text-[11.5px] text-[#5c5a54]", Components.mono_font()]}>
        {@record.model || gettext("Words alone")}
      </span>
      <span class={["inline-flex items-center gap-1.5 font-bold", @tone.fg]}>
        <span class={["size-2 flex-none rounded-full", @tone.dot]}></span>
        <span class="min-w-0">{@kept || Words.result(@record)}</span>
      </span>
      <span class="text-[#5c5a54]">{!@kept && Words.time(@record.ms)}</span>
      <span class="text-[#5c5a54]">{(@kept && Words.cost(nil)) || cost(@record.cost)}</span>
    </button>
    """
  end

  defp name(%{email: email} = person) when not is_nil(email),
    do: MishkaAutomation.People.display(person)

  defp name(_person), do: ""

  defp cost(nil), do: gettext("not counted")
  defp cost(cost), do: "$" <> Decimal.to_string(Decimal.round(cost, 4))
end
