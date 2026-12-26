# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.EvalCases do
  @moduledoc """
  The Cases tab of an eval suite (#69, #242), the template of `MishkaAutomation.EvalCase`'s
  `:eval_cases` table: one line a case with its name and what it asks, who checks it, where it comes
  from, whether it is held back, and its newest result (pass, does not pass, unsteady, got worse or no result, with
  what its check found in two words). A line opens the case's drawer on the page (`eval_case`). On a phone the
  columns fold under the name.

  ## Test ids

  `eval-cases`, `eval-case` (with `data-state`, `data-change`, `data-origin`, `data-held`, `data-wrong`), `eval-cases-skeleton`,
  `eval-cases-empty`, `eval-cases-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Evals
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @impl true
  def name, do: :eval_cases

  @impl true
  def label, do: gettext("Cases")

  @impl true
  def icon, do: "hero-check-badge"

  @impl true
  def description, do: gettext("An eval suite's cases, one line each, with their newest result")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="eval-cases">
      <div class="grid grid-cols-[minmax(0,2.4fr)_90px_minmax(0,1.1fr)_100px_minmax(0,1fr)] gap-3 border-b border-[#ecebe6] px-2 pb-2 text-[10.5px] font-bold text-[#6f6d68] max-[760px]:hidden">
        <span>{gettext("Case")}</span>
        <span>{gettext("Decided by")}</span>
        <span>{gettext("Added from")}</span>
        <span>{gettext("Set")}</span>
        <span>{gettext("Last result")}</span>
      </div>
      <div :if={@loading?} class="mk-late flex flex-col gap-1 pt-2" data-testid="eval-cases-skeleton">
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
        data-testid="eval-cases-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="check" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No case here")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("A case is one example: an input, and what a good answer to it has.")}
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="eval-cases-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    kase = assigns.record
    result = loaded(kase.last_result)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(kase))
      |> assign(:result, result)
      |> assign(:tone, Design.tone(Words.case_tone(result)))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={JS.push("eval_case", value: %{id: @record.id})}
      class={[
        "mk-row grid w-full cursor-pointer grid-cols-[minmax(0,2.4fr)_90px_minmax(0,1.1fr)_100px_minmax(0,1fr)] items-center gap-3 border-0 border-b border-[#f2f1ec] bg-transparent px-2 py-2.5 text-left font-[inherit] max-[760px]:grid-cols-1 max-[760px]:gap-1",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="eval-case"
      data-state={@result && @result.state}
      data-change={@result && @result.change}
      data-origin={@record.origin}
      data-held={to_string(@record.held)}
      data-wrong={to_string(not is_nil(@record.wrong_at))}
    >
      <span class="min-w-0">
        <span class="block truncate text-[13px] font-bold text-[#17161a]">{@record.name}</span>
        <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
          {Evals.asks(@record.subject, @record.input)}
        </span>
      </span>
      <span class="text-[12px] font-semibold text-[#3a382f]">{Words.grader(@record)}</span>
      <span class="truncate text-[12px] font-semibold text-[#3a382f]">{Words.origin(@record)}</span>
      <span>
        <Components.chip :if={@record.wrong_at}>{gettext("Wrong")}</Components.chip>
        <Components.chip :if={@record.held and is_nil(@record.wrong_at)}>
          {gettext("Held back")}
        </Components.chip>
        <span
          :if={!@record.held and is_nil(@record.wrong_at)}
          class="text-[12px] font-medium text-[#6f6d68]"
        >
          {gettext("For learning")}
        </span>
      </span>
      <span class={["inline-flex items-center gap-1.5 text-[12px] font-bold", @tone.fg]}>
        <span class={["size-2 flex-none rounded-full", @tone.dot]}></span>
        {Words.case_result(@result)}
      </span>
    </button>
    """
  end

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(result), do: result
end
