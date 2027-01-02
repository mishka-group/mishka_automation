# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Parts do
  @moduledoc """
  The blocks of the Evals page (#329, design board Evals), as the design draws them: the five
  numbers at the top, the strip under them (a run of every suite, what it gave, or the latest run),
  the table of suites, "Try a model before you switch", "Got worse since the last change", "When
  they run" and the card for a plugin developer; and what its drawers show. Each press is an event
  of the page (`MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Index`) or a link.

  Every share stands beside its counts. What Automation cannot do yet is drawn pale, with what it
  waits for in its words, never as a number: the parts with no suite yet (`later_rows/1`) and the
  changes that do not start a run yet.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Evals, EvalSuite, Plugins}
  alias MishkaAutomation.Evals.{Night, UseModel}
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @grid "grid grid-cols-[minmax(0,1fr)_54px_168px_122px_146px_68px] items-center gap-3.5"
  @strip "flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-3.5"
  @listed 20

  @tiles %{
    l: "bg-[#eeedfb] text-[#4f4bcc]",
    b: "bg-[#eef1fb] text-[#3d55b8]",
    g: "bg-[#e9f6ef] text-[#177a53]",
    a: "bg-[#fbf0e3] text-[#8a5a00]",
    n: "bg-[#f2f1ec] text-[#5c5a54]",
    r: "bg-[#fbeef1] text-[#a23a52]"
  }

  @doc "The columns of the table, one above the other in its head, its rows and the parts with no suite yet."
  @spec grid() :: String.t()
  def grid, do: @grid

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp strip, do: @strip
  defp tile_class(tone), do: Map.fetch!(@tiles, tone)

  ## The numbers at the top

  @doc "The five numbers, each a button that shows what it counts."
  attr(:numbers, :map, required: true)
  attr(:full, :map, default: nil)

  attr(:fulls, :map,
    default: nil,
    doc: "the newest full run of each site, for a master on All sites"
  )

  attr(:night, :map, required: true)
  attr(:user, :map, required: true)

  def tiles(assigns) do
    assigns = assign(assigns, :tiles, tiles_of(assigns))

    ~H"""
    <div
      class="grid grid-cols-5 gap-3.5 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2 max-[640px]:gap-2.5"
      data-testid="evals-tiles"
    >
      <button
        :for={tile <- @tiles}
        type="button"
        phx-click="tile"
        phx-value-tile={tile.key}
        class={[
          card(),
          "mk-card flex cursor-pointer items-center gap-3 px-4 py-3.5 text-start text-[#1b1a18] max-[640px]:px-3"
        ]}
        data-testid={"evals-tile-" <> tile.key}
      >
        <span class={[
          "flex h-[38px] w-[38px] flex-none items-center justify-center rounded-[10px]",
          tile_class(tile.tone)
        ]}>
          <Components.glyph name={tile.icon} size={18} />
        </span>
        <span class="min-w-0">
          <span class="block text-[10.5px] font-bold text-[#6f6d68]">{tile.label}</span>
          <span
            class={[
              "block text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-role="value"
          >
            {(is_integer(tile.value) && Localized.number(tile.value)) || tile.value}
          </span>
          <span class="block text-[11px] font-medium text-[#6f6d68]" data-role="note">
            {tile.note}
          </span>
        </span>
      </button>
    </div>
    """
  end

  defp tiles_of(%{numbers: numbers} = assigns) do
    {full, full_note} = full_tile(assigns)

    [
      %{
        key: "suites",
        label: gettext("Suites"),
        value: numbers.views.parts,
        note: suites_note(length(missing_parts())),
        icon: "beaker",
        tone: :l
      },
      %{
        key: "cases",
        label: gettext("Cases"),
        value: numbers.cases.all,
        note: gettext("with a known answer"),
        icon: "list",
        tone: :b
      },
      %{
        key: "passing",
        label: gettext("Passing"),
        value: Words.floored(numbers.passing, numbers.counted) || gettext("n/a"),
        note: passing_note(numbers),
        icon: "checkc",
        tone: passing_tone(numbers)
      },
      %{
        key: "worse",
        label: gettext("Got worse"),
        value: numbers.worse,
        note: gettext("since the last change"),
        icon: "warn",
        tone: if(numbers.worse > 0, do: :a, else: :n)
      },
      %{
        key: "full",
        label: gettext("Last full run"),
        value: full,
        note: full_note,
        icon: "clock",
        tone: :n
      }
    ]
  end

  defp suites_note(0), do: gettext("one for every AI part")

  defp suites_note(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 AI part has none yet}}\n* {{{$count} AI parts have none yet}}",
        count: count
      )

  defp passing_note(%{counted: 0}), do: gettext("nothing was checked yet")

  defp passing_note(numbers),
    do:
      gettext("{$passing} of {$counted} on the models in use",
        passing: numbers.passing,
        counted: numbers.counted
      )

  defp passing_tone(%{counted: 0}), do: :n
  defp passing_tone(%{views: %{failing: failing}}) when failing > 0, do: :a
  defp passing_tone(_numbers), do: :g

  defp full_tile(%{fulls: %{rows: []}}), do: {gettext("none yet"), gettext("on no site")}

  defp full_tile(%{fulls: %{rows: [newest | _older] = rows}}) do
    case Enum.count(rows, &(&1.state == :running)) do
      0 -> {WorkflowParts.ago(newest.finished_at), gettext("on {$site}", site: newest.site.name)}
      _some -> {gettext("running"), gettext("see the bar below")}
    end
  end

  defp full_tile(%{full: nil, night: night}), do: {gettext("none yet"), night_note(night)}

  defp full_tile(%{full: %{state: :running}}),
    do: {gettext("running"), gettext("see the bar below")}

  defp full_tile(%{full: full, user: user}),
    do: {WorkflowParts.ago(full.finished_at), full_note(full, user)}

  defp night_note(%{on?: true, hour: hour}),
    do: gettext("every night at {$hour}", hour: Night.clock(hour))

  defp night_note(_off), do: gettext("the night run is off")

  defp full_note(%{why: "night"} = full, _user),
    do: gettext("in the night, {$time}", time: lasted(full))

  defp full_note(%{by_id: id} = full, %{id: id}),
    do: gettext("by you, {$time}", time: lasted(full))

  defp full_note(full, _user), do: gettext("by hand, {$time}", time: lasted(full))

  defp lasted(%{cases: 0}), do: gettext("no case ran")

  defp lasted(%{could_not: could_not, ms: ms}) when could_not > 0,
    do: gettext("{$time}, {$count} could not run", time: Words.time(ms), count: could_not)

  defp lasted(%{ms: ms}), do: Words.time(ms)

  @doc "Which suite of the full run `full` has its turn, counted from 1."
  @spec turn(map()) :: pos_integer()
  def turn(%{ended: ended, suite_ids: suites, state: :running}),
    do: ended |> Kernel.+(1) |> min(max(length(suites), 1))

  def turn(%{ended: ended}), do: max(ended, 1)

  ## The strip

  @doc """
  Under the numbers: how far the run of every suite is, with Stop the run; what it gave, until it
  is closed; what an example is, on a site with none; else the latest run.
  """
  attr(:numbers, :map, required: true)
  attr(:full, :map, default: nil)
  attr(:site, :string, default: nil, doc: "the name of its site, for a master on All sites")
  attr(:closed, :string, default: nil)
  attr(:first, :any, default: nil, doc: "where the first example is written, nil when nowhere")
  attr(:writer?, :boolean, default: false)

  def strip(%{full: %{state: :running} = full} = assigns) do
    of = length(full.suite_ids)
    current = loaded(full.current)
    share = part_share(current)

    assigns =
      assigns
      |> assign(:share, div(full.ended * 100 + share, max(of, 1)))
      |> assign(
        :title,
        gettext("Running every suite: {$at} of {$of}", at: turn(full), of: of) <>
          name_of(current)
      )

    ~H"""
    <section
      class={[strip(), "border-[#dcdaf7] bg-[#faf9ff]"]}
      data-testid="evals-strip-running"
    >
      <span class={[
        "flex h-9 w-9 flex-none items-center justify-center rounded-[10px] mk-pulse-i",
        tile_class(:l)
      ]}>
        <Components.glyph name="beaker" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={[
          "flex flex-wrap items-center gap-2 text-[15px] font-semibold text-[#17161a]",
          Components.space_font()
        ]}>
          {@title}
          <Components.site_label :if={@site} name={@site} testid="evals-strip-site" />
        </div>
        <div
          class="mt-2 h-1.5 overflow-hidden rounded bg-[#e4e2f7]"
          role="progressbar"
          aria-label={gettext("Suites that ran")}
          aria-valuemin="0"
          aria-valuemax="100"
          aria-valuenow={@share}
        >
          <div
            class="h-full rounded bg-[#6d69e6] transition-[width] duration-700"
            style={"width: #{@share}%"}
          >
          </div>
        </div>
      </div>
      <Components.action_button
        :if={@writer?}
        variant={:danger_outline}
        icon="stop"
        phx-click="stop_all"
        phx-value-id={@full.id}
        data-testid="evals-stop-all"
      >
        {gettext("Stop the run")}
      </Components.action_button>
    </section>
    """
  end

  def strip(assigns) do
    case {ended(assigns), assigns.numbers} do
      {%{} = full, _numbers} -> assigns |> assign(:full, full) |> ended_strip()
      {nil, %{cases: %{all: 0}}} -> empty_strip(assigns)
      {nil, %{latest: %{} = run}} -> assigns |> assign(:run, run) |> latest_strip()
      _nothing_ran -> not_run_strip(assigns)
    end
  end

  # A run a person started and that ended within the hour, until its note is closed.
  defp ended(%{full: %{why: "hand", finished_at: %DateTime{} = at} = full, closed: closed}) do
    if full.id != closed and DateTime.diff(DateTime.utc_now(), at) < 3600, do: full
  end

  defp ended(_assigns), do: nil

  defp ended_strip(assigns) do
    assigns = assign(assigns, title: ended_title(assigns.full), clean?: clean?(assigns.full))

    ~H"""
    <section
      class={[
        strip(),
        (@clean? && "border-[#cfe9dc] bg-[#f6fbf8]") || "border-[#f0e1b8] bg-[#fffdf6]"
      ]}
      data-testid="evals-strip-ended"
      data-tone={if(@clean?, do: "ok", else: "warn")}
    >
      <span class={[
        "flex h-9 w-9 flex-none items-center justify-center rounded-[10px]",
        tile_class((@clean? && :g) || :a)
      ]}>
        <Components.glyph name={(@clean? && "checkc") || "warn"} size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@title}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">
          {ended_text(@full, @numbers)}
        </div>
      </div>
      <Components.action_button
        :if={@full.worse > 0}
        phx-click="show_worse"
        data-testid="evals-show-worse"
      >
        {gettext("Show what got worse")}
      </Components.action_button>
      <Components.action_button
        :if={@full.could_not > 0}
        phx-click="tile"
        phx-value-tile="full"
        data-testid="evals-show-each"
      >
        {gettext("Show each suite")}
      </Components.action_button>
      <Components.action_button
        variant={:icon}
        icon="x"
        icon_size={13}
        label={gettext("Close this note")}
        phx-click="close_note"
        phx-value-id={@full.id}
        data-testid="evals-close-note"
      />
    </section>
    """
  end

  # Green only when every suite ran to its end and gave a result, and nothing got worse.
  defp clean?(%{state: :done, worse: 0, no_result: 0, ran: ran, ended: ran, cases: cases}),
    do: cases > 0

  defp clean?(_full), do: false

  defp ended_title(%{state: :stopped} = full),
    do:
      gettext("The run was stopped at suite {$at} of {$of}: {$cases}",
        at: turn(full),
        of: length(full.suite_ids),
        cases: cases_pass(full)
      )

  defp ended_title(%{ran: ran, ended: ran, cases: cases, reused: cases} = full) when cases > 0,
    do: gettext("Nothing changed, so no model was asked: {$cases}", cases: cases_pass(full))

  defp ended_title(%{ran: ran, ended: ran} = full),
    do: gettext("Every suite ran: {$cases}", cases: cases_pass(full))

  defp ended_title(%{ran: ran, ended: ended} = full),
    do:
      gettext("{$ran} of {$of} suites ran: {$cases}",
        ran: ran,
        of: ended,
        cases: cases_pass(full)
      )

  defp cases_pass(%{cases: cases, no_result: cases}), do: gettext("no case gave a result")

  defp cases_pass(%{passing: passing, cases: cases, no_result: none}),
    do: gettext("{$passing} of {$counted} cases pass", passing: passing, counted: cases - none)

  defp ended_text(full, numbers) do
    [
      could_not_text(full),
      cut_text(full),
      full.ran > 0 && worse_text(full, numbers),
      full.no_result > 0 &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 case gave no result.}}\n* {{{$count} cases gave no result.}}",
          count: full.no_result
        ),
      kept_text(full),
      full.cases > 0 && gettext("It took {$time}.", time: Words.time(full.ms)),
      run_cost_text(full)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp kept_text(%{reused: kept, cases: cases}) when kept > 0 and kept < cases,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 case did not change and was not asked again.}}\n* {{{$count} cases did not change and were not asked again.}}",
        count: kept
      )

  defp kept_text(_full), do: nil

  defp could_not_text(%{could_not: 0}), do: nil

  defp could_not_text(%{could_not: count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 suite could not run, so it is not checked.}}\n* {{{$count} suites could not run, so they are not checked.}}",
        count: count
      )

  # A suite that was stopped before its last case, by itself or with the whole run.
  defp cut_text(%{ended: ended, ran: ran, could_not: could_not}) when ended > ran + could_not,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 suite was stopped before its last case and keeps the result of its run before.}}\n* {{{$count} suites were stopped before their last case and keep the result of their run before.}}",
        count: ended - ran - could_not
      )

  defp cut_text(_full), do: nil

  defp worse_text(%{worse: 0, could_not: 0}, _numbers), do: gettext("Nothing got worse.")

  defp worse_text(%{worse: 0}, _numbers),
    do: gettext("Nothing got worse in the suites that ran.")

  defp worse_text(%{worse: worse}, numbers) do
    names =
      for %{worse: count, suite: suite} when count > 0 <- numbers.runs,
          do: "\"#{suite.shown_name}\""

    gettext(
      ".input {$count :number}\n.match $count\none {{1 case got worse since the last change, in {$suites}.}}\n* {{{$count} cases got worse since the last change, in {$suites}.}}",
      count: worse,
      suites: Enum.join(Enum.take(names, 3), ", ")
    )
  end

  defp empty_strip(assigns) do
    ~H"""
    <section class={[strip(), "border-[#dcdaf7] bg-[#faf9ff]"]} data-testid="evals-strip-empty">
      <span class={[
        "flex h-9 w-9 flex-none items-center justify-center rounded-[10px]",
        tile_class(:l)
      ]}>
        <Components.glyph name="beaker" size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("No case yet, so nothing is checked")}
        </div>
        <div class="mt-[3px] max-w-[720px] text-[12.5px] font-medium text-[#5c5a54]">
          {gettext(
            "A case is one example: something you ask, and what a good answer has. Write a few, run them, and this page tells you when a change makes the answers worse."
          )}
        </div>
      </div>
      <Components.action_button
        :if={@first}
        variant={:primary}
        icon="plus"
        navigate={@first}
        data-testid="evals-first-case"
      >
        {gettext("Write the first case")}
      </Components.action_button>
    </section>
    """
  end

  defp not_run_strip(assigns) do
    ~H"""
    <section
      class={[card(), "flex flex-wrap items-center gap-3 px-4 py-[11px]"]}
      data-testid="evals-strip-not-run"
    >
      <span class="text-[12.5px] font-semibold text-[#17161a]">
        {gettext("No suite has run yet. Press the play button of one to see where it stands.")}
      </span>
    </section>
    """
  end

  defp latest_strip(assigns) do
    ~H"""
    <.link
      navigate={Routes.eval_suite_path(@run.suite.id, "runs")}
      class={[
        card(),
        "mk-card flex flex-wrap items-center gap-3 px-4 py-[11px] text-inherit no-underline"
      ]}
      data-testid="evals-strip-latest"
    >
      <span class="inline-flex items-center gap-[7px] text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]">
        <span class={["h-[7px] w-[7px] rounded-full", Words.pill(@run).dot]}></span>
        {gettext("Latest run")}
      </span>
      <span class="min-w-0 flex-[1_1_300px] text-[12.5px] font-semibold text-[#17161a]">
        {gettext("The cases of \"{$suite}\" ran", suite: @run.suite.shown_name)}
        <Components.site_label
          :if={name = site_of(@run.suite)}
          name={name}
          testid="evals-latest-site"
        />
        <span class="ms-1 text-[11.5px] font-medium text-[#6f6d68]" data-role="why">
          {Evals.why(@run.suite.subject, @run.why)}
        </span>
      </span>
      <Components.pill entry={Words.pill(@run)} testid="evals-latest-pill" />
      <span class={["text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
        {WorkflowParts.ago(@run.finished_at)}
      </span>
    </.link>
    """
  end

  defp part_share(%{cases: cases, done: done}) when cases > 0, do: div(done * 100, cases)
  defp part_share(_none), do: 0

  defp name_of(%{suite: %{shown_name: name}}), do: " · " <> name
  defp name_of(_none), do: ""

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(value), do: value

  # The name of a record's site, loaded for a master on All sites alone.
  defp site_of(%{site: %{name: name}}), do: name
  defp site_of(_one_site), do: nil

  ## The suites

  @doc """
  The table of suites (`MishkaAutomation.EvalSuite`'s `:eval_suites`, a gervaz table that reads what
  `url_state` keeps) with its search and its views.
  """
  attr(:url_state, :map, required: true)
  attr(:view, :string, required: true)
  attr(:q, :string, default: nil)
  attr(:numbers, :map, default: nil)
  attr(:user, :map, required: true)

  def table(assigns) do
    counts = (assigns.numbers && assigns.numbers.views) || %{}

    assigns =
      assign(assigns,
        options: [
          %{value: "parts", label: gettext("All parts"), count: counts[:parts]},
          %{value: "failing", label: gettext("Failing"), count: counts[:failing]},
          %{value: "plugins", label: gettext("From plugins"), count: counts[:plugins]},
          %{value: "workflows", label: gettext("Of workflows"), count: counts[:workflows]}
        ]
      )

    ~H"""
    <section
      class={[card(), "min-w-0 overflow-hidden", Components.card_mode(:sheet)]}
      data-testid="evals-table"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3 max-[980px]:px-0">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("A suite for every AI part")}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("Press a suite to open its cases. The last column says what a failure stops.")}
          </div>
        </div>
        <div class="flex flex-wrap items-center gap-2 max-[640px]:w-full">
          <div
            class={[
              "relative w-[190px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
              "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
              "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
            ]}
            data-testid="evals-search"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="evals-search-form"
              resource={MishkaAutomation.Evals.Page.Search}
              current_user={@user}
              submit={:external}
              defaults={%{q: @q}}
            />
            <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
              <Components.glyph name="search" size={14} />
            </span>
          </div>
          <Components.segmented
            options={@options}
            value={@view}
            event="view"
            param="view"
            label={gettext("Which suites")}
            testid="evals-view"
          />
        </div>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id={table_id(@user)}
        resource={EvalSuite}
        current_user={@user}
        url_state={@url_state}
      >
        <:table_footer :let={shown}>
          <span :if={@numbers} class={["max-w-[640px]", muted()]} data-testid="evals-foot">
            {foot(@view, shown, @numbers)}
          </span>
        </:table_footer>
      </.live_component>
    </section>
    """
  end

  @doc "The id of the table of suites as `user` reads it: another site's is another table."
  @spec table_id(map()) :: String.t()
  def table_id(%{site_id: site_id}), do: "evals-suites-#{site_id || "all"}"

  defp foot("failing", _counts, _numbers),
    do: gettext("Suites whose last run is under their own bar.")

  defp foot("plugins", _counts, numbers),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Suites that hold cases a plugin ships: 1 case.}}\n* {{Suites that hold cases a plugin ships: {$count} cases.}}",
        count: numbers.cases.plugin
      )

  defp foot("workflows", counts, numbers),
    do:
      gettext(
        "A workflow with an AI step has its own suite, and it goes with the workflow. Showing {$shown} of {$total}.",
        shown: counts.shown,
        total: numbers.views.workflows
      )

  defp foot(_parts, counts, numbers),
    do:
      gettext("Showing {$shown} of {$total} suites. The ones that need a look come first.",
        shown: counts.shown,
        total: numbers.views.parts
      )

  @doc """
  The parts of Automation that use a model and have no suite yet, pale under the last row, with no
  number. A part leaves this list the day a subject is installed for it
  (`MishkaAutomation.Evals.Subject`, `part`); one that is not built at all, a bot, is named in one line.
  """
  def later_rows(assigns) do
    assigns = assign(assigns, parts: missing_parts(), grid: @grid)

    ~H"""
    <div
      :for={part <- @parts}
      class={[
        @grid,
        "border-b border-[#f0efea] bg-[#fcfbf9] px-5 py-[11px]",
        Components.card_mode(:row)
      ]}
      data-testid="evals-later"
      data-part={part}
    >
      <span class="flex min-w-0 items-center gap-[11px]">
        <span class="h-[34px] w-2 flex-none rounded bg-[#e4e2dc]"></span>
        <span class="min-w-0">
          <span class="block text-[13.5px] font-bold text-[#6f6d68]">{Words.part(part)}</span>
          <span class="mt-0.5 block truncate text-[11.5px] font-medium text-[#6f6d68] max-[980px]:whitespace-normal">
            {later_text(part)}
          </span>
        </span>
      </span>
      <span class="text-end text-[13.5px] font-semibold text-[#6f6d68] max-[980px]:hidden">
        {gettext("none")}
      </span>
      <span class="max-[980px]:hidden"></span>
      <span class="text-end text-[10.5px] font-bold text-[#6f6d68] max-[980px]:text-start">
        {gettext("no suite yet")}
      </span>
      <span class="max-[980px]:hidden"></span>
      <span class="max-[980px]:hidden"></span>
    </div>
    <p
      class="m-0 border-b border-[#f0efea] px-5 py-2.5 text-[11.5px] font-medium text-[#6f6d68] max-[980px]:px-0"
      data-testid="evals-not-built"
    >
      {gettext("Bots get their suite the day they are here.")}
    </p>
    """
  end

  @doc "The built parts of Automation no installed subject tests."
  @spec missing_parts() :: [atom()]
  def missing_parts do
    tested =
      for subject <- Plugins.all(:eval_subjects),
          values = Plugins.values(subject),
          values.provided,
          do: values.part

    (EvalSuite.parts() -- [:bots]) -- tested
  end

  defp later_text(:steps),
    do: gettext("Its suites come with the AI steps.")

  defp later_text(:tools),
    do:
      gettext(
        "An agent picks the right tool and stays inside its policy. Its cases are not written yet."
      )

  defp later_text(:knowledge), do: gettext("Its suite comes with Knowledge.")

  defp later_text(:hub),
    do: gettext("Another AI finds the right tool of this site. Its cases are not written yet.")

  defp later_text(:checks),
    do: gettext("A check says yes and no where a person would. Its cases are not written yet.")

  defp later_text(:builder),
    do: gettext("A sentence becomes the workflow a person meant. Its cases are not written yet.")

  defp later_text(:safety),
    do: gettext("No answer gives a secret away or breaks a rule. Its cases are not written yet.")

  attr(:stops, :atom, required: true)

  @doc "What a failure of a suite stops, as the pill of its row: its words go over two lines in a narrow column, so none runs under the buttons beside it."
  def gate(assigns) do
    ~H"""
    <span
      class={[
        "inline-block max-w-full rounded-[12px] px-[9px] py-[3px] text-start text-[10.5px] leading-[1.35] font-bold",
        gate_class(@stops)
      ]}
      data-role="stops"
    >
      {Words.stops(@stops)}
    </span>
    """
  end

  defp gate_class(:nothing), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp gate_class(:everything), do: "bg-[#17161a] text-white"
  defp gate_class(_one), do: "bg-[#f2f1fc] text-[#4f4bcc]"

  ## Under the table

  @doc """
  "Try a model before you switch": the suites tried last with their share on each model, the model in use
  framed; the trial that runs now, with Stop; and what the last one gave until it is closed.
  """
  attr(:matrix, :map, default: nil)
  attr(:trial, :map, default: nil)
  attr(:closed, :string, default: nil)
  attr(:busy?, :boolean, default: false, doc: "a run of every suite is on")
  attr(:may?, :boolean, required: true)
  attr(:every_site?, :boolean, default: false)

  def models(assigns) do
    assigns =
      assign(assigns,
        cannot: cannot_try(assigns),
        running: running_trial(assigns.trial),
        ended: ended_trial(assigns.trial, assigns.closed)
      )

    ~H"""
    <section id="models" class={[card(), "p-5"]} data-testid="evals-models">
      <div class="flex flex-wrap items-start justify-between gap-2.5">
        <div class="flex-[1_1_220px]">
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("Try a model before you switch")}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("The same cases on each model, side by side. A trial changes nothing.")}
          </div>
        </div>
        <span :if={@may?} title={@cannot}>
          <Components.action_button
            icon="beaker"
            phx-click="try_model"
            disabled={is_binary(@cannot)}
            data-testid="evals-try-model"
          >
            {gettext("Try a model")}
          </Components.action_button>
        </span>
      </div>
      <.trial_running :if={@running} trial={@running} may?={@may?} />
      <.trial_ended :if={@ended} trial={@ended} may?={@may?} />
      <div :if={is_nil(@matrix)} class="mt-3.5 flex flex-col gap-1.5" aria-busy="true">
        <div :for={_ <- 1..4} class="mk-skel h-[30px] rounded-lg"></div>
      </div>
      <p
        :if={@matrix && (@matrix.rows == [] or @matrix.models == [])}
        class="m-0 mt-3.5 rounded-xl border border-dashed border-[#dedcd5] bg-[#faf9f6] px-3.5 py-3 text-[12px] font-medium leading-[1.55] text-[#6f6d68]"
        data-testid="evals-models-none"
      >
        {none_text(@matrix, @every_site?)}
      </p>
      <.matrix :if={@matrix && @matrix.rows != [] && @matrix.models != []} matrix={@matrix} />
    </section>
    """
  end

  # On All sites the form asks for the site, and says what holds that one.
  defp cannot_try(%{every_site?: true}), do: nil
  defp cannot_try(%{trial: %{state: :running}}), do: gettext("A trial is running")
  defp cannot_try(%{busy?: true}), do: gettext("Every suite is running")
  defp cannot_try(%{matrix: %{rows: []}}), do: gettext("No workflow's suite has a case to run")
  defp cannot_try(_ready), do: nil

  defp none_text(_matrix, true),
    do: gettext("No suite of any site was tried on a model yet. The ones tried last show here.")

  defp none_text(%{rows: []}, _every_site?),
    do: gettext("The suite of a workflow with an AI step can be tried here once it has a case.")

  defp none_text(_no_model, _every_site?),
    do: gettext("No suite ran yet, so there is nothing to put side by side.")

  defp running_trial(%{state: :running} = trial), do: trial
  defp running_trial(_none), do: nil

  # A trial that ended within the day, until its note is closed.
  defp ended_trial(%{id: id}, id), do: nil

  defp ended_trial(%{state: state, finished_at: %DateTime{} = at} = trial, _closed)
       when state != :running do
    if DateTime.diff(DateTime.utc_now(), at, :hour) < 24, do: trial
  end

  defp ended_trial(_trial, _closed), do: nil

  attr(:trial, :map, required: true)
  attr(:may?, :boolean, required: true)

  defp trial_running(%{trial: trial} = assigns) do
    current = loaded(trial.current)
    of = max(length(trial.suite_ids), 1)

    assigns =
      assign(assigns,
        share: div(trial.ended * 100 + part_share(current), of),
        title:
          gettext("Trying {$model}: suite {$at} of {$of}",
            model: trial.model || gettext("another model"),
            at: turn(trial),
            of: of
          ) <> name_of(current)
      )

    ~H"""
    <div
      class="mt-3.5 rounded-xl border border-[#dcdaf7] bg-[#faf9ff] px-[13px] py-[11px]"
      data-testid="evals-trial-running"
    >
      <div class="flex items-center justify-between gap-2.5">
        <span class="flex min-w-0 flex-wrap items-center gap-2 text-[12.5px] font-bold text-[#17161a]">
          {@title}
          <Components.site_label :if={name = site_of(@trial)} name={name} testid="evals-trial-site" />
        </span>
        <button
          :if={@may?}
          type="button"
          phx-click="stop_trial"
          class="cursor-pointer border-none bg-transparent p-0 text-[11.5px] font-extrabold text-[#a23a52]"
          data-testid="evals-trial-stop"
        >
          {gettext("Stop")}
        </button>
      </div>
      <div
        class="mt-2 h-1.5 overflow-hidden rounded bg-[#e4e2f7]"
        role="progressbar"
        aria-label={gettext("Suites that were tried")}
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@share}
      >
        <div
          class="h-full rounded bg-[#6d69e6] transition-[width] duration-700"
          style={"width: #{@share}%"}
        >
        </div>
      </div>
    </div>
    """
  end

  attr(:trial, :map, required: true)
  attr(:may?, :boolean, required: true)

  defp trial_ended(%{trial: trial} = assigns) do
    {tone, title, text} = trial_said(trial)
    assigns = assign(assigns, tone: tone, title: title, text: text, cannot: cannot_use(trial))

    ~H"""
    <div
      class={[
        "mt-3.5 rounded-xl border px-[13px] py-3",
        (@tone == :ok && "border-[#cfe9dc] bg-[#f3f8f4]") || "border-[#f0e1b8] bg-[#fffdf6]"
      ]}
      data-testid="evals-trial-ended"
      data-tone={@tone}
    >
      <div class="flex flex-wrap items-center gap-2 text-[13px] font-bold text-[#17161a]">
        {@title}
        <Components.site_label :if={name = site_of(@trial)} name={name} testid="evals-trial-site" />
      </div>
      <div class="mt-[3px] text-[12px] font-medium leading-[1.55] text-[#5c5a54]">{@text}</div>
      <div class="mt-[9px] flex flex-wrap gap-2">
        <span :if={@may?} title={@cannot}>
          <Components.action_button
            class="h-8!"
            phx-click="use_trial"
            phx-value-id={@trial.id}
            disabled={is_binary(@cannot)}
            data-testid="evals-trial-use"
          >
            {gettext("Use it where it passes")}
          </Components.action_button>
        </span>
        <Components.action_button
          :for={run <- Enum.take(@trial.tried, 3)}
          class="h-8!"
          navigate={Routes.eval_suite_path(run.suite_id, "models")}
          data-testid="evals-trial-open"
        >
          {run.suite.shown_name}
        </Components.action_button>
        <Components.action_button
          class="h-8!"
          phx-click="close_trial"
          phx-value-id={@trial.id}
          data-testid="evals-trial-close"
        >
          {gettext("Close the result")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  # Why no part can take the model that was tried, nil when one may.
  defp cannot_use(%{asked_for: %{"share" => "fifth"}}),
    do: gettext("A first look tries one case in five. Try every case before you use it.")

  defp cannot_use(%{model: nil}), do: gettext("This model is gone, or it is turned off now.")

  defp cannot_use(%{tried: tried}) do
    if not Enum.any?(tried, &(&1.standing == :above and UseModel.takes?(&1.suite))),
      do: gettext("No suite that reached its bar can take this model now.")
  end

  # What a trial that is over says: how many suites reach their bar, which do not, which gave nothing.
  defp trial_said(%{tried: tried} = trial) do
    by = Enum.group_by(tried, & &1.standing)
    above = Enum.count(tried, &(&1.standing == :above))
    judged = Enum.count(tried, &(&1.standing != :none))

    text =
      [
        fall_text(by[:under]),
        unsure_text(by[:unsure]),
        nothing_text(by[:none]),
        first_look(trial.asked_for),
        (judged > 0 or trial.cost) && cost_text(trial),
        gettext("Nothing was changed.")
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" ")

    tone = if(judged > 0 and above == length(tried), do: :ok, else: :warn)
    {tone, trial_title(trial, above, judged), text}
  end

  defp trial_title(%{model: nil} = trial, above, judged),
    do: trial_title(%{trial | model: gettext("another model")}, above, judged)

  defp trial_title(%{state: :stopped, model: model}, _above, _judged),
    do: gettext("The trial of {$model} was stopped", model: model)

  defp trial_title(%{model: model}, _above, 0),
    do: gettext("The trial of {$model} gave no result", model: model)

  defp trial_title(%{model: model}, above, judged), do: above_text(model, above, judged)

  @cent Decimal.new("0.01")

  # What a full run cost, by `cost_text/1`; one that asked no model cost nothing.
  defp run_cost_text(%{cost: nil, unpriced: unpriced}) when unpriced != true, do: nil
  defp run_cost_text(full), do: cost_text(full)

  defp run_cost(%{unpriced: true} = full), do: cost_text(full)
  defp run_cost(%{cost: cost}), do: Words.cost(cost)

  # A sum with a call nobody knows the price of is the least it cost, and says so from a cent on. A
  # trial no call of which has a price is never said to cost nothing.
  defp cost_text(%{cost: nil}), do: Words.unpriced()

  defp cost_text(%{cost: cost, unpriced: true}) do
    if Decimal.gte?(cost, @cent),
      do:
        gettext("It cost at least {$cost}: a model it asks has no price.", cost: Words.cost(cost)),
      else: Words.unpriced()
  end

  defp cost_text(%{cost: cost}), do: gettext("It cost {$cost}.", cost: Words.cost(cost))

  defp above_text(model, above, judged),
    do:
      gettext(
        ".input {$of :number}\n.match $of\none {{On {$model}: {$above} of 1 suite reaches its bar}}\n* {{On {$model}: {$above} of {$of} suites reach their bar}}",
        model: model,
        above: above,
        of: judged
      )

  defp fall_text(nil), do: nil
  defp fall_text(runs), do: gettext("Under their bar: {$suites}.", suites: shares(runs))

  defp unsure_text(nil), do: nil

  defp unsure_text(runs),
    do:
      gettext("Under their bar, but with too few cases to be sure: {$suites}.",
        suites: shares(runs)
      )

  # Each reason once, with the suites it holds for.
  defp nothing_text(nil), do: nil

  defp nothing_text(runs) do
    runs
    |> Enum.group_by(&(&1.failure || gettext("no case gave a result")), & &1.suite.shown_name)
    |> Enum.map_join(" ", fn {why, names} ->
      gettext("Not tried: {$suites}. {$why}", suites: Enum.join(names, ", "), why: why)
    end)
  end

  defp first_look(%{"share" => "fifth"}),
    do: gettext("One case in five was tried, so this is a first look.")

  defp first_look(_every), do: nil

  defp shares(runs),
    do:
      Enum.map_join(runs, ", ", fn run ->
        "#{run.suite.shown_name} #{Words.floored(run.passing, run.cases - run.no_result)}"
      end)

  attr(:matrix, :map, required: true)

  defp matrix(assigns) do
    assigns =
      assign(assigns, :columns, "132px repeat(#{length(assigns.matrix.models)}, minmax(0, 1fr))")

    ~H"""
    <div class="overflow-x-auto" data-testid="evals-matrix">
      <div
        class="mt-3.5 grid min-w-[360px] gap-[5px] text-[10.5px] font-bold text-[#5c5a54]"
        style={"grid-template-columns: #{@columns}"}
      >
        <span></span>
        <span
          :for={model <- @matrix.models}
          class="overflow-hidden text-ellipsis whitespace-nowrap text-center"
          title={model.name}
        >
          {model.name}
        </span>
      </div>
      <div class="mt-1.5 flex min-w-[360px] flex-col gap-[5px]">
        <div
          :for={row <- @matrix.rows}
          class="grid items-center gap-[5px]"
          style={"grid-template-columns: #{@columns}"}
          data-testid="evals-matrix-row"
        >
          <span class="min-w-0">
            <.link
              navigate={Routes.eval_suite_path(row.suite.id, "models")}
              class="block overflow-hidden text-ellipsis whitespace-nowrap text-[12px] font-bold text-[#17161a] no-underline"
              title={row.suite.shown_name}
            >
              {row.suite.shown_name}
            </.link>
            <Components.site_label
              :if={name = site_of(row.suite)}
              name={name}
              testid="evals-matrix-site"
            />
          </span>
          <.cell :for={model <- @matrix.models} cell={row.cells[model.id]} suite={row.suite} />
        </div>
      </div>
    </div>
    <div class={["mt-3 flex flex-wrap items-center gap-3 text-[11px]", muted()]}>
      <.key class="border border-[#cfe9dc] bg-[#edf7f1]">{gettext("at its bar")}</.key>
      <.key class="border border-[#f0e1b8] bg-[#fdf3dc]">{gettext("under it, not proven")}</.key>
      <.key class="border border-[#f0d5dc] bg-[#fbeef1]">{gettext("under it for sure")}</.key>
      <.key class="border-2 border-[#17161a]">{gettext("the model in use")}</.key>
    </div>
    """
  end

  attr(:class, :string, required: true)
  slot(:inner_block, required: true)

  defp key(assigns) do
    ~H"""
    <span class="inline-flex items-center gap-[5px]">
      <span class={["h-2.5 w-2.5 rounded-[3px]", @class]}></span>{render_slot(@inner_block)}
    </span>
    """
  end

  attr(:cell, :map, default: nil)
  attr(:suite, :map, required: true)

  defp cell(%{cell: cell} = assigns) when is_nil(cell) or cell.standing == :none do
    ~H"""
    <span
      class="flex h-[30px] items-center justify-center rounded-lg border border-dashed border-[#e2e0da] text-[11px] text-[#8b8983]"
      title={gettext("Not tried on this model")}
    >
      –
    </span>
    """
  end

  defp cell(%{cell: %{run: run}} = assigns) do
    of = run.cases - run.no_result
    assigns = assign(assigns, share: Words.floored(run.passing, of), of: of)

    ~H"""
    <.link
      navigate={Routes.eval_suite_path(@suite.id, "models")}
      class={[
        "flex h-[30px] items-center justify-center rounded-lg text-[11px] font-semibold no-underline",
        Components.mono_font(),
        cell_class(@cell.standing),
        (@cell.in_use? && "border-2 border-[#17161a]") || "border",
        @cell.old? && "opacity-50"
      ]}
      title={cell_title(@cell, @of)}
      data-testid="evals-matrix-cell"
      data-standing={@cell.standing}
      data-in-use={@cell.in_use?}
    >
      {@share}
    </.link>
    """
  end

  defp cell_title(%{run: run, old?: true}, of),
    do:
      gettext("{$passing} of {$of} cases pass. Tried before the workflow changed.",
        passing: run.passing,
        of: of
      )

  defp cell_title(%{run: run}, of),
    do: gettext("{$passing} of {$of} cases pass", passing: run.passing, of: of)

  defp cell_class(:above), do: "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"
  defp cell_class(:unsure), do: "border-[#f0e1b8] bg-[#fdf3dc] text-[#8a5a00]"
  defp cell_class(:under), do: "border-[#f0d5dc] bg-[#fbeef1] text-[#a23a52]"

  @doc "The examples that passed in the run before and do not in the newest one, each a button."
  attr(:broke, :list, required: true)
  attr(:worse, :integer, required: true)
  attr(:suites, :integer, required: true)

  def worse(assigns) do
    ~H"""
    <section id="worse" class={[card(), "p-5"]} data-testid="evals-worse">
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div class="min-w-0 flex-[1_1_260px]">
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("Got worse since the last change")}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("Cases that passed before and do not pass now. Press one to see why.")}
          </div>
        </div>
        <span
          class={[
            "inline-flex items-center whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
            (@worse > 0 && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#f2f1ec] text-[#5c5a54]"
          ]}
          data-testid="evals-worse-count"
        >
          {worse_count(@worse, @suites)}
        </span>
      </div>
      <p
        :if={@broke == []}
        class="m-0 mt-3 rounded-xl bg-[#faf9f6] px-3.5 py-3 text-[12px] font-medium text-[#6f6d68]"
        data-testid="evals-worse-none"
      >
        {gettext("No case that passed before fails now.")}
      </p>
      <div class="mt-3 flex flex-col gap-2">
        <button
          :for={one <- @broke}
          type="button"
          phx-click="broke"
          phx-value-id={one.result.id}
          class="mk-card block w-full cursor-pointer rounded-[13px] border border-[#f0e1b8] bg-[#fffaf0] px-3.5 py-3 text-start text-[#1b1a18]"
          data-testid="evals-broke"
        >
          <span class="flex flex-wrap items-center gap-2">
            <span class="size-2 flex-none rounded-full bg-[#e0a23a]"></span>
            <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
              {one.result.name}
            </span>
            <Components.chip class="bg-white!">{one.suite.shown_name}</Components.chip>
            <Components.site_label
              :if={name = site_of(one.suite)}
              name={name}
              testid="evals-broke-site"
            />
            <Components.chip :if={one.kase} class="bg-white!">
              {Words.grader(one.kase)}
            </Components.chip>
          </span>
          <span class="mt-2 grid grid-cols-2 gap-2 max-[640px]:grid-cols-1">
            <span class="block rounded-[9px] bg-[#edf7f1] px-2.5 py-2">
              <span class="block text-[10px] font-bold text-[#177a53]">{gettext("Expected")}</span>
              <span class="mt-0.5 block text-xs font-medium text-[#17161a] [overflow-wrap:anywhere]">
                {expected(one.kase, one.names)}
              </span>
            </span>
            <span class="block rounded-[9px] bg-[#fdf3dc] px-2.5 py-2">
              <span class="block text-[10px] font-bold text-[#8a5a00]">{gettext("Got")}</span>
              <span class="mt-0.5 block text-xs font-medium text-[#17161a] [overflow-wrap:anywhere]">
                {got(one.result)}
              </span>
            </span>
          </span>
          <span class={["mt-[7px] block text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
            {gettext("since the run {$ago}", ago: WorkflowParts.ago(one.run.finished_at))}
          </span>
        </button>
      </div>
      <p :if={@worse > length(@broke) and @broke != []} class={["m-0 mt-2.5", muted()]}>
        {gettext("The {$count} newest. Each suite lists its own.", count: length(@broke))}
      </p>
    </section>
    """
  end

  defp worse_count(0, _suites), do: gettext("none")

  defp worse_count(cases, 1),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 case in 1 suite}}\n* {{{$count} cases in 1 suite}}",
        count: cases
      )

  defp worse_count(cases, suites),
    do: gettext("{$cases} cases in {$suites} suites", cases: cases, suites: suites)

  @doc ~s(What a good answer has, in the words of the checks of a case, with what they name: "This note is in the first 3 results: Refund policy".)
  @spec expected(map() | nil, [String.t()]) :: String.t()
  def expected(nil, _names), do: gettext("The case was removed since.")

  def expected(kase, names) do
    said = kase.expect |> Evals.checks() |> Enum.map_join(" ", & &1.expects)

    case names do
      [] -> said
      names -> gettext("{$said}: {$names}", said: said, names: Enum.join(names, ", "))
    end
  end

  @doc "What came instead, as the check that decided it said."
  @spec got(map()) :: String.t()
  def got(result) do
    case Words.verdict(result) do
      %{reason: reason} when is_binary(reason) -> reason
      _none -> Words.case_result(result)
    end
  end

  @doc "When the suites run by themselves, with what does not start one yet pale."
  attr(:night, :map, required: true)
  attr(:cases, :integer, required: true)
  attr(:may_change?, :boolean, default: false)

  def whens(assigns) do
    assigns = assign(assigns, :lines, when_lines(assigns.night, assigns.cases))

    ~H"""
    <section class={[card(), "p-5"]} data-testid="evals-whens">
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("When they run")}</h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("Nobody has to remember. The change itself starts them.")}
          </div>
        </div>
        <Components.action_button
          icon="edit"
          class="h-8!"
          phx-click="edit_when"
          disabled={!@may_change?}
          title={!@may_change? && gettext("It takes the settings of Automation to change it")}
          data-testid="evals-when-edit"
        >
          {gettext("Change")}
        </Components.action_button>
      </div>
      <div class="mt-3 grid grid-cols-2 gap-x-4 gap-y-3 max-[640px]:grid-cols-1">
        <div
          :for={line <- @lines}
          class={["flex items-start gap-2.5", line.how == :off && "opacity-70"]}
          data-testid={"evals-when-" <> line.key}
          data-how={line.how}
        >
          <span class={[
            "flex h-7 w-7 flex-none items-center justify-center rounded-lg",
            tile_class(line.tone)
          ]}>
            <Components.glyph name={line.icon} size={14} />
          </span>
          <span class="min-w-0">
            <span class="flex flex-wrap items-center gap-1.5 text-[12.5px] font-bold text-[#17161a]">
              {line.title}
              <span
                :if={line.how != :on}
                class={[
                  "rounded-[20px] px-2 py-px text-[10.5px] font-bold",
                  (line.how == :always && "bg-[#f2f1fc] text-[#4f4bcc]") ||
                    "bg-[#f2f1ec] text-[#5c5a54]"
                ]}
              >
                {how_text(line.how)}
              </span>
            </span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{line.text}</span>
          </span>
        </div>
      </div>
    </section>
    """
  end

  defp how_text(:always), do: gettext("always")
  defp how_text(:off), do: gettext("off")

  defp when_lines(night, cases) do
    [
      %{
        key: "publish",
        title: gettext("Before a publish"),
        text:
          gettext(
            "When what its models are sent changed, a workflow's cases are tried on the draft, beside the live version."
          ),
        icon: "flow",
        tone: :b,
        how: :always
      },
      %{
        key: "model",
        title: gettext("On a model change"),
        text:
          gettext(
            "Before a publish with another model a workflow's cases run on it, and before a new one reads the notes, the Knowledge suite."
          ),
        icon: "spark",
        tone: :b,
        how: :always
      },
      %{
        key: "changes",
        title: gettext("When what a suite tests changes"),
        text: gettext("After as many changes as the suite says, such as new notes."),
        icon: "loop",
        tone: :b,
        how: :on
      },
      night_line(night, cases),
      %{
        key: "prompt",
        title: gettext("On a new prompt version, lesson or skill"),
        text:
          gettext(
            "A prompt at its publish, a skill before its version is live, on the cases of the workflows that use it."
          ),
        icon: "doc",
        tone: :a,
        how: :always
      },
      %{
        key: "tool",
        title: gettext("When a tool or its policy changes"),
        text:
          gettext("The suites whose work may call it. One set to run only by hand waits for you."),
        icon: "plug",
        tone: :g,
        how: how(night.on_tool?)
      },
      %{
        key: "plugin",
        title: gettext("When a plugin is updated"),
        text: gettext("The suites with its cases, steps or tools, once the CMS starts with it."),
        icon: "git",
        tone: :r,
        how: how(night.on_plugin?)
      }
    ]
  end

  defp how(on?), do: if(on?, do: :on, else: :off)

  defp night_line(%{on?: true, hour: hour}, cases) when cases > 0,
    do: %{
      key: "night",
      title: gettext("Every night"),
      text:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 case at {$hour}, so slow drift shows.}}\n* {{{$count} cases at {$hour}, so slow drift shows.}}",
          count: cases,
          hour: Night.clock(hour)
        ) <> " " <> Words.by_hand(),
      icon: "clock",
      tone: :n,
      how: :on
    }

  defp night_line(%{on?: true, hour: hour}, _none),
    do: %{
      key: "night",
      title: gettext("Every night"),
      text:
        gettext("The suites set to run each night start at {$hour}.", hour: Night.clock(hour)) <>
          " " <> Words.by_hand(),
      icon: "clock",
      tone: :n,
      how: :on
    }

  defp night_line(_off, _cases),
    do: %{
      key: "night",
      title: gettext("Every night"),
      text: gettext("Slow drift does not show by itself."),
      icon: "clock",
      tone: :n,
      how: :off
    }

  @command "mix automation.eval --suite my_plugin"

  @doc "The dark card that says where the examples of the site come from, a plugin developer's command folded under it."
  attr(:cases, :map, required: true)

  def developer(assigns) do
    assigns = assign(assigns, :command, @command)

    ~H"""
    <Components.dark_block
      tag="section"
      class="rounded-2xl px-5 py-[18px] text-white"
      data-testid="evals-developer"
    >
      <div class="flex items-center gap-2 text-[13px] font-bold">
        <Components.glyph name="book" size={15} />{gettext("Where the cases come from")}
      </div>
      <div class="mt-2.5 grid grid-cols-3 gap-2">
        <div :for={{count, words} <- sources(@cases)}>
          <div class={["text-lg font-semibold text-white", Components.space_font()]}>
            {Localized.number(count)}
          </div>
          <div class="text-[11px] font-medium text-[#a8a5a0]">{words}</div>
        </div>
      </div>
      <details class="mt-3 border-t border-[#2c2a31] pt-3" data-testid="evals-developer-more">
        <summary class="cursor-pointer text-xs font-bold text-white">
          {gettext("For a plugin developer")}
        </summary>
        <div class="mt-2 text-xs font-medium leading-[1.6] text-[#b3b0a8]">
          {gettext(
            "A plugin may bring its own cases. They show here and run with their suite. This command stops a release of the plugin whose cases do not pass. The guide is docs/evals-plugins.md."
          )}
        </div>
        <div class="mt-2.5 flex items-center gap-2 rounded-[10px] border border-[#2c2a31] bg-[#1f1e24] py-2 ps-3 pe-2">
          <span
            class={[
              "min-w-0 flex-auto text-[11.5px] leading-[1.6] text-[#c9c7d1] [overflow-wrap:anywhere]",
              Components.mono_font()
            ]}
            dir="ltr"
          >
            {@command}
          </span>
          <button
            type="button"
            phx-click={LivePage.copy(@command)}
            class="inline-flex cursor-pointer items-center gap-1.5 rounded-[7px] border border-white/15 bg-transparent px-[9px] py-[3px] text-[10.5px] font-bold text-white"
            data-testid="evals-copy"
          >
            <Components.glyph name="copy" size={11} />{gettext("Copy")}
          </button>
        </div>
      </details>
    </Components.dark_block>
    """
  end

  defp sources(cases),
    do:
      [
        {cases.run, gettext("from runs a person approved or rejected")},
        {cases.hand, gettext("written by hand")},
        {cases.plugin, gettext("shipped by plugins")}
      ] ++ if(cases.sample > 0, do: [{cases.sample, gettext("samples")}], else: [])

  ## The drawers

  @doc ~s("Where the cases come from".)
  attr(:cases, :map, required: true)

  def cases_drawer(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="evals-drawer-cases">
      <Components.drawer_section title={gettext("Sources")}>
        <.bars bars={
          for {count, words} <- sources(@cases),
              do: %{label: words, value: count, share: share(count, @cases.all), tone: :ok}
        } />
        <p class="m-0 mt-2 text-[11.5px] text-[#6f6d68]">
          {gettext(
            "Addresses, numbers, keys and names in the ones from runs were taken out by rules, and read by a person before saving."
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("How they are split")}>
        <Components.drawer_rows rows={[
          {gettext("For training"), @cases.all - @cases.held},
          {gettext("Held back"), @cases.held}
        ]} />
      </Components.drawer_section>
      <Components.drawer_note tone={:info}>
        {gettext(
          "A held-back case is never shown to a lesson or a prompt proposal, so a prompt cannot be tuned to pass it."
        )}
      </Components.drawer_note>
    </div>
    """
  end

  @doc ~s("By suite": how many of each suite's cases pass, the lowest share first.)
  attr(:runs, :list, required: true)

  def suites_drawer(assigns) do
    runs = Enum.sort_by(assigns.runs, &share(&1.passing, &1.cases - &1.no_result))

    assigns =
      assign(assigns, runs: Enum.take(runs, @listed), more: max(length(runs) - @listed, 0))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="evals-drawer-suites">
      <Components.drawer_note :if={@runs == []}>
        {gettext("No suite was checked yet.")}
      </Components.drawer_note>
      <Components.drawer_section :if={@runs != []} title={gettext("By suite")}>
        <.bars bars={
          for run <- @runs, counted = run.cases - run.no_result do
            %{
              label: run.suite.shown_name,
              site: site_of(run.suite),
              value: gettext("{$passing} of {$cases}", passing: run.passing, cases: counted),
              share: share(run.passing, counted),
              tone: Words.tone(run)
            }
          end
        } />
        <p :if={@more > 0} class={["m-0 mt-2", muted()]}>
          {gettext("The {$count} lowest. {$more} more are in the table.",
            count: length(@runs),
            more: @more
          )}
        </p>
      </Components.drawer_section>
    </div>
    """
  end

  @doc ~s("The last full run": its sums, and how each of its suites did.)
  attr(:full, :map, default: nil)
  attr(:runs, :list, default: [])
  attr(:night, :map, required: true)

  def full_drawer(%{full: nil} = assigns) do
    ~H"""
    <Components.drawer_note testid="evals-drawer-full">
      {gettext("No run of every suite yet. Next one: {$next}.", next: next_text(@night))}
    </Components.drawer_note>
    """
  end

  def full_drawer(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="evals-drawer-full">
      <Components.drawer_section title={gettext("The run")}>
        <Components.drawer_rows rows={[
          {gettext("Pass"),
           gettext("{$passing} of {$cases}",
             passing: @full.passing,
             cases: @full.cases - @full.no_result
           ), "evals-full-passing"},
          {gettext("Suites that ran"),
           gettext("{$ran} of {$of}", ran: @full.ran, of: length(@full.suite_ids)), "evals-full-ran"},
          {gettext("Could not run"), @full.could_not, "evals-full-could-not"},
          {gettext("Got worse"), @full.worse},
          {gettext("No result"), @full.no_result},
          {gettext("Took"), Words.time(@full.ms)},
          {gettext("Cost"), run_cost(@full), "evals-full-cost"},
          {gettext("Models"), models_text(@runs)},
          {gettext("Next one"), next_text(@night)}
        ]} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("By suite")}>
        <Components.drawer_list items={
          for run <- @runs,
              do: %{
                title: run.suite.shown_name,
                note: Words.kept(run) || Words.result(run),
                tone: note_tone(run)
              }
        } />
      </Components.drawer_section>
    </div>
    """
  end

  @doc """
  "The last full run" of every site, for a master on All sites: one row a site, the newest first, with what
  it gave, and a button that shows its suites. `show_fulls` asks the page for more rows.
  """
  attr(:fulls, :map, required: true)
  attr(:writer?, :boolean, default: false)

  def fulls_drawer(assigns) do
    ~H"""
    <div class="flex flex-col gap-3" data-testid="evals-drawer-fulls">
      <Components.drawer_note :if={@fulls.rows == []}>
        {gettext("No site has had a run of every suite yet.")}
      </Components.drawer_note>
      <div
        :for={full <- @fulls.rows}
        class="flex flex-wrap items-center gap-2.5 rounded-xl border border-[#ecebe6] px-3.5 py-3"
        data-testid="evals-fulls-row"
        data-site={full.site_id}
      >
        <span class="min-w-0 flex-[1_1_220px]">
          <Components.site_label name={full.site.name} testid="evals-fulls-site" />
          <span class="mt-1 block text-[12px] font-medium text-[#5c5a54]">{fulls_text(full)}</span>
        </span>
        <Components.action_button
          :if={full.state == :running and @writer?}
          variant={:danger_outline}
          class="h-8!"
          phx-click="stop_all"
          phx-value-id={full.id}
          data-testid="evals-fulls-stop"
        >
          {gettext("Stop the run")}
        </Components.action_button>
        <Components.action_button
          class="h-8!"
          phx-click="show_full"
          phx-value-id={full.id}
          data-testid="evals-fulls-open"
        >
          {gettext("Show each suite")}
        </Components.action_button>
      </div>
      <Components.action_button
        :if={@fulls.more?}
        class="h-9! self-start"
        phx-click="show_fulls"
        data-testid="evals-fulls-more"
      >
        {gettext("Show 10 more")}
      </Components.action_button>
    </div>
    """
  end

  defp fulls_text(%{state: :running} = full),
    do: gettext("Running suite {$at} of {$of}", at: turn(full), of: length(full.suite_ids))

  defp fulls_text(full),
    do:
      gettext("{$ago}: {$cases}",
        ago: WorkflowParts.ago(full.finished_at),
        cases: cases_pass(full)
      )

  defp note_tone(run) do
    case Words.tone(run) do
      :bad -> :danger
      tone -> tone
    end
  end

  defp models_text(runs) do
    case for(%{model: model} when is_binary(model) <- runs, uniq: true, do: model) do
      [] -> gettext("none was needed")
      models -> Enum.join(models, ", ")
    end
  end

  defp next_text(%{on?: true, hour: hour}),
    do: gettext("tonight at {$hour}", hour: Night.clock(hour))

  defp next_text(_off), do: gettext("off")

  @doc "Why a case got worse: what was expected, what came, and what that stops."
  attr(:one, :map, required: true)

  def broke_drawer(assigns) do
    ~H"""
    <div class="flex flex-col gap-4 text-[12.5px]" data-testid="evals-drawer-broke">
      <Components.drawer_section title={gettext("Expected")}>
        <p class="m-0 font-medium text-[#17161a]">{expected(@one.kase, @one.names)}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Got")}>
        <p class="m-0 font-medium text-[#17161a]">{got(@one.result)}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("When it changed")}>
        <p class="m-0 font-medium text-[#17161a]">
          {gettext("It passed in the run before and does not pass in the one of {$ago}: {$why}.",
            ago: WorkflowParts.ago(@one.run.finished_at),
            why: Evals.why(@one.suite.subject, @one.run.why)
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_note tone={:warn}>
        {(@one.suite.stops == :nothing &&
            gettext("This suite only warns, so nothing was stopped.")) ||
          gettext("A failure of this suite stops: {$what}.", what: Words.stops(@one.suite.stops))}
      </Components.drawer_note>
      <div class="flex justify-end">
        <Components.action_button
          variant={:primary}
          navigate={Routes.eval_suite_path(@one.suite.id, "cases") <> "&show=failing"}
          data-testid="evals-broke-open"
        >
          {gettext("Open the suite")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  attr(:bars, :list, required: true)

  defp bars(assigns) do
    ~H"""
    <div class="flex flex-col gap-2.5">
      <div :for={bar <- @bars}>
        <div class="flex items-baseline justify-between gap-3 text-[12.5px]">
          <span class="min-w-0 font-semibold text-[#3a382f] [overflow-wrap:anywhere]">
            {bar.label}
            <Components.site_label :if={bar[:site]} name={bar.site} testid="evals-bar-site" />
          </span>
          <span class="flex-none font-bold text-[#17161a]">{bar.value}</span>
        </div>
        <div class="mt-1.5 h-1.5 overflow-hidden rounded bg-[#f0efea]">
          <div
            class={["h-full rounded", Design.tone(bar.tone).dot]}
            style={"width: #{bar.share}%"}
          >
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp share(_count, 0), do: 0
  defp share(count, all), do: div(count * 100, all)
end
