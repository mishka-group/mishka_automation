# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.EvalCandidates do
  @moduledoc """
  "Wait for you" on the Cases tab of an eval suite (#331), the template of
  `MishkaAutomation.EvalCandidate`'s `:eval_candidates` table: one line a run that waits to be read,
  with what it started with and how it came. A line opens the run's drawer on the page (`eval_read`). On a
  phone the columns fold under the first.

  ## Test ids

  `eval-candidates`, `eval-candidate` (with `data-why`), `eval-candidates-skeleton`,
  `eval-candidates-empty`, `eval-candidates-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Evals
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Run.Words, as: RunWords
  alias MishkaAutomationWeb.Templates.{Helpers, WorkflowParts}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :eval_candidates

  @impl true
  def label, do: gettext("Runs that wait")

  @impl true
  def icon, do: "hero-inbox"

  @impl true
  def description, do: gettext("Runs that wait for a person to say what they are, one line each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="eval-candidates">
      <div class="grid grid-cols-[minmax(0,2.4fr)_minmax(0,1.6fr)_110px] gap-3 border-b border-[#ecebe6] px-2 pb-2 text-[10.5px] font-bold text-[#6f6d68] max-[760px]:hidden">
        <span>{gettext("Run")}</span>
        <span>{gettext("Why it waits")}</span>
        <span>{gettext("Ran")}</span>
      </div>
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-1 pt-2"
        data-testid="eval-candidates-skeleton"
      >
        <span :for={_ <- 1..5} class="mk-skel h-11 rounded-lg"></span>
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
        data-testid="eval-candidates-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="check" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No run waits")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext(
            "A run waits here when a person refuses its card, or when you press Read your runs."
          )}
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="eval-candidates-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    assigns = assign(assigns, :new?, TableTemplate.just_arrived?(assigns.record))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={JS.push("eval_read", value: %{id: @record.id})}
      class={[
        "mk-row grid w-full cursor-pointer grid-cols-[minmax(0,2.4fr)_minmax(0,1.6fr)_110px] items-center gap-3 border-0 border-b border-[#f2f1ec] bg-transparent px-2 py-2.5 text-left font-[inherit] max-[760px]:grid-cols-1 max-[760px]:gap-1",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="eval-candidate"
      data-why={@record.why}
    >
      <span class="min-w-0">
        <span class="block truncate text-[13px] font-bold text-[#17161a]">
          {gettext("Run {$number}", number: RunWords.number(@record.run))}
        </span>
        <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
          {Evals.asks("workflow.steps", %{"start" => @record.run.input})}
        </span>
      </span>
      <span class="truncate text-[12px] font-semibold text-[#3a382f]">{Words.waits(@record)}</span>
      <span class="text-[12px] font-medium text-[#6f6d68]">{WorkflowParts.ago(@record.run.inserted_at)}</span>
    </button>
    """
  end
end
