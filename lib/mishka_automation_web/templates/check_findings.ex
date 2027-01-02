# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.CheckFindings do
  @moduledoc """
  "Findings" on Checks and learning (#337), the template of `MishkaAutomation.Finding`'s
  `:check_findings` table: one line a finding, with its check, where it is, what became of it (new,
  known, fixed or over) and how its repair went (`MishkaAutomation.Evals.Repairs`). A line opens the finding's drawer
  in its section (`finding_open`, sent to `MishkaAutomationWeb.Checks.Findings.target/0`). On a phone the
  columns fold under the first, each with its name.

  An empty list says what the view and what it is kept to mean, and offers the next press: every view
  (`findings`), and every check, pack and workflow (`every`), both the section's.

  ## Test ids

  `check-findings`, `check-finding` (with `data-seen` and `data-verdict`), in it `finding-check`,
  `finding-where`, `finding-seen`, `finding-repair` and, for a master, `finding-site`;
  `check-findings-skeleton`, `check-findings-empty` (`check-findings-all`, `check-findings-every`), `check-findings-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Checks.{Findings, Words}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @grid "grid-cols-[minmax(0,2fr)_minmax(0,1.2fr)_minmax(0,1.2fr)_128px_136px]"

  @impl true
  def name, do: :check_findings

  @impl true
  def label, do: gettext("Findings")

  @impl true
  def icon, do: "hero-shield-check"

  @impl true
  def description, do: gettext("What the checks found, one line each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns,
        grid: @grid,
        section: Findings.target(),
        none: none(state),
        seen: Helpers.filter_value(state, :seen),
        kept?: only(state) != nil,
        loading?: state.loading == :loading and state.loading_type != :more
      )

    ~H"""
    <div id={@static.id} data-testid="check-findings">
      <div class={[
        "grid gap-3 border-b border-[#ecebe6] px-2 pb-2 text-[10.5px] font-bold text-[#6f6d68] max-[760px]:hidden",
        @grid
      ]}>
        <span>{gettext("Finding")}</span>
        <span>{gettext("Check")}</span>
        <span>{gettext("Where")}</span>
        <span>{gettext("Seen")}</span>
        <span>{gettext("Repair")}</span>
      </div>
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-1 pt-2"
        data-testid="check-findings-skeleton"
      >
        <span :for={_ <- 1..4} class="mk-skel h-11 rounded-lg"></span>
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
        data-testid="check-findings-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#e9f6ef] text-[#177a53]">
          <Components.glyph name="check" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{@none.title}</div>
        <div class="text-xs font-medium text-[#6f6d68]">{@none.text}</div>
        <div class="mt-1 flex flex-wrap justify-center gap-2">
          <Components.action_button
            :if={@seen != "any"}
            phx-click={JS.push("findings", target: @section, value: %{view: "all"})}
            data-testid="check-findings-all"
          >
            {if @kept?, do: gettext("Show all its findings"), else: gettext("Show all findings")}
          </Components.action_button>
          <Components.action_button
            :if={@kept?}
            phx-click={JS.push("every", target: @section)}
            data-testid="check-findings-every"
          >
            {gettext("Show every check")}
          </Components.action_button>
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="check-findings-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp none(state) do
    view =
      case Helpers.filter_value(state, :seen) do
        every when every in [nil, "any"] -> "all"
        seen -> seen
      end

    Words.none(view, only(state))
  end

  # What the list is kept to, in the words of an empty one.
  defp only(state) do
    words = Helpers.filter_value(state, :q)
    names = [:check, :pack, :workflow, :run]

    case for(name <- names, Helpers.filter_value(state, name), do: name) do
      _kept when is_binary(words) -> {:words, words}
      [] -> nil
      [:check] -> gettext("this check")
      [:pack] -> gettext("this pack")
      [:workflow] -> gettext("this workflow")
      [:run] -> gettext("this run")
      _more -> gettext("what is picked above")
    end
  end

  @impl true
  def render_item(assigns) do
    finding = assigns.record

    assigns =
      assign(assigns,
        grid: @grid,
        section: Findings.target(),
        new?: TableTemplate.just_arrived?(finding),
        site: MishkaAutomationWeb.Helpers.row_site(finding, assigns.state),
        seen: Words.seen(finding),
        repair: Words.repair(finding)
      )

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={JS.push("finding_open", target: @section, value: %{id: @record.id})}
      class={[
        "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-[#f2f1ec] bg-transparent px-2 py-2.5 text-left font-[inherit] max-[760px]:grid-cols-1 max-[760px]:gap-1",
        @grid,
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="check-finding"
      data-seen={@record.seen}
      data-verdict={@record.verdict}
    >
      <span class="min-w-0">
        <span class="line-clamp-2 text-[13px] font-bold text-[#17161a]">{@record.said}</span>
        <span
          :if={@site}
          class="text-[11px] font-semibold text-[#6f6d68]"
          data-testid="finding-site"
        >
          {@site}
        </span>
      </span>
      <span class="min-w-0" data-testid="finding-check">
        <span class="block truncate text-[12.5px] font-semibold text-[#3a382f]">
          {@record.check_name}
        </span>
        <span class="block text-[11px] font-medium text-[#6f6d68]">
          {Words.kind(@record.kind)}<span :if={@record.verdict == :no_result}> · {gettext(
            "gave no answer"
          )}</span>
        </span>
      </span>
      <span
        class="min-w-0 truncate text-[12px] font-medium text-[#5c5a54]"
        title={Words.place(@record)}
        data-testid="finding-where"
      >
        {Words.place(@record)}
      </span>
      <span
        class={[
          "text-[12px] font-bold",
          seen_class(@seen.tone)
        ]}
        data-testid="finding-seen"
      >
        {@seen.text}
      </span>
      <span
        class={["text-[12px] font-semibold", seen_class((@repair && @repair.tone) || :mute)]}
        data-testid="finding-repair"
      >
        {@repair && @repair.text}
        <span
          :if={@record.lesson}
          class="block text-[11px] text-[#4f4bcc]"
          title={@record.lesson.title}
          data-testid="finding-lesson"
        >
          {gettext("Led to a lesson")}
        </span>
      </span>
    </button>
    """
  end

  defp seen_class(:danger), do: "text-[#a23a52]"
  defp seen_class(:warn), do: "text-[#8a5a00]"
  defp seen_class(:ok), do: "text-[#177a53]"
  defp seen_class(:mute), do: "text-[#6f6d68]"
end
