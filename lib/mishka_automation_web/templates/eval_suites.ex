# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.EvalSuites do
  @moduledoc """
  The rows of the Evals page (#329, design board Evals), the template of
  `MishkaAutomation.EvalSuite`'s table (`MishkaAutomation.Resources.Fragments.EvalSuiteAdmin`): one row
  a suite with its name, its part and who ships its examples, how many there are, its last fourteen
  runs or how far the one that runs now is, the share that passes with what stands behind it
  (`MishkaAutomationWeb.Evals.Words.passing/1`), what a failure stops, Run this suite now and Open its
  cases. A suite that cannot be checked or has no example says so in place of a share.

  The page draws the search and the views, and answers `run_suite`, `retry` and `clear`. With
  every suite shown, the parts of Automation with no suite yet follow the last row
  (`MishkaAutomationWeb.Evals.Parts.later_rows/1`). Its foot is the slot `table_footer`, given the
  table's counts.

  Below 980px the rows are cards (`MishkaAutomationWeb.Components.card_mode/1`).

  ## Test ids

  `evals-row` (with `data-suite`), `evals-loading`, `evals-error`, `evals-retry`, `evals-empty`,
  `evals-clear`, `evals-more`; in a row `evals-row-run`, `evals-row-open`, `evals-row-busy`,
  `evals-row-bars`, and the `data-role`s `name`, `cases`, `share`, `line`, `stops`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Resources.Checks.EvalReach
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.{Parts, Words}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @bars 14
  @icon "mk-b2 inline-flex h-[30px] w-[30px] flex-none cursor-pointer items-center justify-center rounded-[9px] border border-[#ecebe6] bg-white text-[#3a382f] no-underline disabled:cursor-not-allowed disabled:opacity-45 max-[980px]:h-11 max-[980px]:w-11"
  @button "mk-b2 inline-flex cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"

  @impl true
  def name, do: :eval_suites

  @impl true
  def label, do: gettext("Evals")

  @impl true
  def icon, do: "hero-beaker"

  @impl true
  def description, do: gettext("One row a suite, with how its last runs went")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)
    q = Helpers.filter_value(state, :q)

    assigns =
      assigns
      |> assign_new(:table_footer, fn -> [] end)
      |> assign(:grid, Parts.grid())
      |> assign(:button, @button)
      |> assign(:counts, counts)
      |> assign(:shown, counts.shown)
      |> assign(:q, q)
      |> assign(:every?, q in [nil, ""] and Helpers.filter_value(state, :view) in [nil, "parts"])
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <div class={Components.card_mode(:frame)}>
        <div class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Suite")}</span>
          <span class="text-end">{gettext("Cases")}</span>
          <span>{gettext("Last 14 runs")}</span>
          <span class="text-end">{gettext("Passing")}</span>
          <span>{gettext("A failure stops")}</span>
          <span></span>
        </div>
        <div
          :if={@loading? and @shown == 0}
          class="flex flex-col"
          aria-busy="true"
          data-testid="evals-loading"
        >
          <div
            :for={width <- ~w(62% 48% 56% 44% 52%)}
            class={[@grid, "border-b border-[#f0efea] px-5 py-[11px]"]}
          >
            <span class="mk-skel h-8 rounded-[7px]" style={"width: #{width}"}></span>
            <span class="mk-skel h-3.5 rounded-[7px]"></span>
            <span class="mk-skel h-[18px] rounded-[7px]"></span>
            <span class="mk-skel h-[26px] rounded-[7px]"></span>
            <span class="mk-skel h-[22px] rounded-[20px]"></span>
            <span class="mk-skel h-[30px] rounded-[7px]"></span>
          </div>
        </div>
        <div id={"#{@static.id}-rows"} phx-update="stream" class={[@loading? && "opacity-60"]}>
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
          />
        </div>
        <Parts.later_rows :if={@every? and !@loading? and !@failed? and !@counts.more?} />
        <Components.list_state
          :if={@failed?}
          status={:error}
          title={gettext("The suites could not be read")}
          text={gettext("The server took too long. Nothing was changed.")}
          testid="evals-error"
        >
          <:action>
            <button
              type="button"
              phx-click="retry"
              class={[@button, "h-9"]}
              data-testid="evals-retry"
            >
              {gettext("Try again")}
            </button>
          </:action>
        </Components.list_state>
        <Components.list_state
          :if={!@loading? and !@failed? and @shown == 0}
          status={:empty}
          title={gettext("No suite matches")}
          text={empty_text(@q)}
          testid="evals-empty"
        >
          <:action>
            <button type="button" phx-click="clear" class={[@button, "h-9"]} data-testid="evals-clear">
              {gettext("Show every suite")}
            </button>
          </:action>
        </Components.list_state>
      </div>
      <div
        :if={!@failed?}
        class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3 max-[980px]:px-0"
      >
        {render_slot(@table_footer, @counts)}
        <div :if={@counts.more?} data-testid="evals-more">
          <Helpers.load_more
            static={@static}
            state={@state}
            myself={@myself}
            label={gettext("Show 20 more")}
            class={"#{@button} h-8"}
          />
        </div>
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  defp empty_text(q) when is_binary(q) and q != "",
    do: gettext("Nothing fits \"{$q}\" in this view.", q: q)

  defp empty_text(_none), do: gettext("There is no suite in this view.")

  @impl true
  def render_item(assigns) do
    suite = assigns.record
    user = assigns.state.current_user
    busy = busy(suite)

    assigns =
      assigns
      |> assign(:grid, Parts.grid())
      |> assign(:icon, @icon)
      |> assign(:passing, Words.passing(suite))
      |> assign(:busy, busy)
      |> assign(:path, Routes.eval_suite_path(suite.id))
      |> assign(:shipper, Words.shipper(suite.shipped_by))
      |> assign(:cannot, cannot(suite, busy, user))
      |> assign(:bars, bars(suite.recent_runs))
      |> assign(:new?, TableTemplate.just_arrived?(suite))
      |> assign(:site, is_nil(user.site_id) && loaded(suite.site))

    ~H"""
    <div
      id={@id}
      class={[
        @grid,
        "mk-row border-b border-[#f0efea] bg-white px-5 py-[11px] text-[#1b1a18]",
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="evals-row"
      data-suite={@record.id}
      data-tone={@passing.tone}
    >
      <.link
        navigate={@path}
        class={[
          "flex min-w-0 items-center gap-[11px] text-inherit no-underline",
          Components.card_mode(:wide)
        ]}
      >
        <span class={["h-[34px] w-2 flex-none rounded", side(@record, @passing)]}></span>
        <span class="min-w-0">
          <span class="flex flex-wrap items-center gap-2">
            <span class="text-[13.5px] font-bold text-[#17161a]" data-role="name">
              {@record.shown_name}
            </span>
            <Components.chip class="px-[7px]! py-px! text-[10.5px]!">
              {Words.part(@record.part)}
            </Components.chip>
            <Components.chip
              :if={@shipper}
              class="border-[#dcdaf7]! bg-[#f2f1fc]! px-[7px]! py-px! text-[10.5px]! text-[#4f4bcc]!"
              testid="evals-row-shipped"
            >
              <Components.glyph name="plug" size={10} />
              {gettext("{$count} from {$plugin}", count: @record.shipped_count, plugin: @shipper)}
            </Components.chip>
          </span>
          <span class="mt-0.5 block truncate text-[11.5px] font-medium text-[#6f6d68] max-[980px]:whitespace-normal">
            <Components.site_label :if={@site} name={@site.name} class="me-1" />
            {@record.proves}
          </span>
        </span>
      </.link>
      <span class={["text-end max-[980px]:text-start", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Cases")}</Components.card_label>
        <span
          class={[
            "text-[13.5px] font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}
          data-role="cases"
        >
          {(@record.cases_count == 0 && gettext("none")) || Localized.number(@record.cases_count)}
        </span>
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Last 14 runs")}</Components.card_label>
        <span :if={@busy} class="block w-full" data-testid="evals-row-busy">
          <span class="block h-1.5 overflow-hidden rounded bg-[#e4e2f7]">
            <span
              class="block h-full bg-[#6d69e6] transition-[width] duration-700"
              style={"width: #{@busy.share}%"}
            ></span>
          </span>
          <span class="mt-1 block text-[10.5px] font-bold text-[#4f4bcc]">{@busy.text}</span>
        </span>
        <span
          :if={!@busy}
          class="flex h-[18px] w-full items-end gap-0.5"
          role="img"
          aria-label={bars_text(@record.recent_runs)}
          title={bars_text(@record.recent_runs)}
          data-testid="evals-row-bars"
        >
          <span :for={bar <- @bars} class={["h-full flex-[1_1_0] rounded-sm", bar]}></span>
        </span>
      </span>
      <span class={["text-end max-[980px]:text-start", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Passing")}</Components.card_label>
        <span
          class={[
            "block text-sm font-semibold tracking-[-0.02em]",
            Components.space_font(),
            (@passing.tone == :ok && "text-[#17161a]") ||
              ((@passing.tone == :warn && "text-[#8a5a00]") || "text-[#6f6d68]")
          ]}
          title={@record.could_not || Words.counts(@record.last_run)}
          data-role="share"
        >
          {@passing.share}
        </span>
        <span
          class={[
            "block text-[10.5px] font-bold",
            (@passing.tone == :warn && "text-[#8a5a00]") || "text-[#6f6d68]"
          ]}
          data-role="line"
        >
          {@passing.line}
        </span>
      </span>
      <span class={Components.card_mode(:cell)}>
        <Components.card_label>{gettext("A failure stops")}</Components.card_label>
        <Parts.gate stops={@record.stops} />
      </span>
      <span class={["flex justify-end gap-1.5", Components.card_mode(:wide)]}>
        <span title={@cannot || gettext("Run this suite now")}>
          <button
            type="button"
            phx-click="run_suite"
            phx-value-id={@record.id}
            disabled={is_binary(@cannot)}
            class={@icon}
            aria-label={@cannot || gettext("Run this suite now")}
            data-testid="evals-row-run"
          >
            <Components.glyph name="play" size={13} />
          </button>
        </span>
        <.link
          navigate={@path}
          class={@icon}
          title={gettext("Open its cases")}
          aria-label={gettext("Open its cases")}
          data-testid="evals-row-open"
        >
          <Components.glyph name="chevr" size={13} stroke="2" />
        </.link>
      </span>
    </div>
    """
  end

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(value), do: value

  defp busy(%{current_run: %{cases: cases, done: done}}) when cases > 0,
    do: %{
      share: div(done * 100, cases),
      text: gettext("case {$at} of {$cases}", at: min(done + 1, cases), cases: cases)
    }

  defp busy(%{current_run: %{}}), do: %{share: 0, text: gettext("starting")}
  defp busy(%{asked_at: %DateTime{}}), do: %{share: 0, text: gettext("waits its turn")}
  defp busy(_idle), do: nil

  # Why its Run cannot be pressed, nil when it can.
  defp cannot(%{unready: %{gone?: true}}, _busy, _user), do: gettext("It is not installed")

  defp cannot(%{unready: %{why: why}}, _busy, _user),
    do: gettext("It cannot be checked: {$why}", why: why)

  defp cannot(%{cases_count: 0}, _busy, _user), do: gettext("It has no case to run")
  defp cannot(_suite, %{}, _user), do: gettext("It is running")

  defp cannot(suite, nil, user) do
    case suite.subject in EvalReach.subjects(user, true) do
      true -> nil
      false -> gettext("You may read it, not run it")
    end
  end

  defp side(_suite, %{tone: :mute}), do: "bg-[#e4e2dc]"
  defp side(%{last_run: run}, _passing), do: bar(run)

  defp bars(runs) do
    runs = runs |> Enum.reverse() |> Enum.map(&bar/1)
    List.duplicate("bg-[#f0efea]", @bars - length(runs)) ++ runs
  end

  defp bar(%{state: :done, worse: worse}) when worse > 0, do: "bg-[#e0a23a]"
  defp bar(%{state: :done, passed: true}), do: "bg-[#8fcfab]"
  defp bar(%{state: :done, cases: cases, no_result: cases}), do: "bg-[#d5d2ca]"
  defp bar(%{state: :done}), do: "bg-[#e7d9ad]"
  defp bar(_stopped), do: "bg-[#d5d2ca]"

  defp bars_text([]), do: gettext("It has not run yet")

  defp bars_text(runs) do
    passed = Enum.count(runs, &(&1.passed == true))

    gettext(
      ".input {$count :number}\n.match $count\none {{1 run: {$passed} at its bar}}\n* {{Last {$count} runs: {$passed} at their bar}}",
      count: length(runs),
      passed: passed
    )
  end
end
