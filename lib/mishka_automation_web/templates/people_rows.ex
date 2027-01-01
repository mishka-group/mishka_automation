# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.PeopleRows do
  @moduledoc """
  The rows of People (#32), the template of `MishkaAutomation.PeopleRow`'s table: one row a person
  with their avatar (and a dot while they are active now), their name and role, what they made,
  the runs they started with a bar, their spend this month against their budget, and the cards
  they answered and that wait for them. A row opens the person's page. Its foot is the page's
  `table_footer` slot, given the table's counts, with "Show more" beside it.

  The page draws the search, the project and the kind (`MishkaAutomationWeb.People.Parts.table/1`)
  and answers `retry` and `clear`. Two things of a row move with no read of it: the run bars take
  their scale from the page's `--people-max-runs`, and the browser hides the active dot once the
  person's five minutes are over (`active_left`).

  Below 980px the rows are cards (`MishkaAutomationWeb.Components.card_mode/1`).

  ## Test ids

  `people-row` (with `data-person`), `people-loading`, `people-error`, `people-retry`,
  `people-empty`, `people-clear`, `people-more`, `people-spend`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, PageFilters, Routes}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.People.{Page, Parts}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.25fr)_92px_minmax(0,1.05fr)_104px] items-center gap-3"
  @button "mk-b2 inline-flex cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f] no-underline"

  @impl true
  def name, do: :people_rows

  @impl true
  def label, do: gettext("People")

  @impl true
  def icon, do: "hero-users"

  @impl true
  def description, do: gettext("One row a person who takes part in Automation")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign_new(:table_footer, fn -> [] end)
      |> assign(:grid, @grid)
      |> assign(:button, @button)
      |> assign(:counts, counts)
      |> assign(:shown, counts.shown)
      |> assign(:q, Helpers.filter_value(state, :q))
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)

    ~H"""
    <div id={@static.id}>
      <PageFilters.site
        table={%{state: @state, static: @static, myself: @myself}}
        class={["mx-5 mb-3", PageFilters.beside()]}
        testid="people-site-filter"
      />
      <div class={Components.card_mode(:frame)}>
        <div class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Person")}</span>
          <span>{gettext("Made")}</span>
          <span>{gettext("Runs started")}</span>
          <span class="truncate">{gettext("Spend this month")}</span>
          <span>{gettext("Cards")}</span>
        </div>
        <div
          :if={@loading? and @shown == 0}
          class="flex flex-col"
          aria-busy="true"
          data-testid="people-loading"
        >
          <div
            :for={width <- ~w(70% 58% 76% 64% 72%)}
            class={[@grid, "border-b border-[#f0efea] px-5 py-[13px]"]}
          >
            <span class="mk-skel h-8 rounded-[7px]" style={"width: #{width}"}></span>
            <span class="mk-skel h-5 rounded-[7px]"></span>
            <span class="mk-skel h-[18px] rounded-[7px]"></span>
            <span class="mk-skel h-[18px] rounded-[7px]"></span>
            <span class="mk-skel h-[26px] rounded-[7px]"></span>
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
        <Parts.people_error :if={@failed?} />
        <div :if={!@loading? and !@failed? and @shown == 0}>
          <Components.list_state
            status={:empty}
            title={gettext("No person matches")}
            text={empty_text(@q)}
            testid="people-empty"
          >
            <:action>
              <button
                type="button"
                phx-click="clear"
                class={[@button, "h-9"]}
                data-testid="people-clear"
              >
                {gettext("Show everyone")}
              </button>
            </:action>
          </Components.list_state>
        </div>
      </div>
      <div
        :if={!@failed?}
        class="flex flex-wrap items-center justify-between gap-2 px-5 py-[11px] max-[980px]:px-0"
      >
        {render_slot(@table_footer, @counts)}
        <button
          :if={@counts.more?}
          type="button"
          phx-click="load_more"
          phx-target={@myself}
          class={[@button, "h-8"]}
          data-testid="people-more"
        >
          {gettext("Show more")}
        </button>
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    record = assigns.record

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:person, record.person)
      |> assign(:new?, TableTemplate.just_arrived?(record))
      |> assign(:all_sites, is_nil(assigns.state.current_user.site_id))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.person_path(@person.id)}
      class={[
        @grid,
        "mk-row border-b border-[#f0efea] px-5 py-[11px] text-[#1b1a18] no-underline",
        Components.card_mode(:row),
        "max-[980px]:bg-white",
        @new? && "mk-new"
      ]}
      data-testid="people-row"
      data-person={@person.id}
    >
      <span class={["flex min-w-0 items-center gap-2.5", Components.card_mode(:cell)]}>
        <span class="flex min-w-0 items-center gap-2.5">
          <span class={[
            "relative inline-flex h-8 w-8 flex-none items-center justify-center rounded-full text-[11px] font-extrabold",
            DecisionParts.avatar_class(@person.name)
          ]}>
            {MishkaAutomation.People.initials(@person.name)}
            <span
              :if={@person.live?}
              id={"#{@id}-live-#{DateTime.to_unix(@person.last_seen)}"}
              class="absolute -right-0.5 -bottom-0.5 flex h-[9px] w-[9px]"
              style={"animation: mk-gone 0s linear #{@person.active_left}s forwards"}
              title={gettext("active now")}
            >
              <span class="h-full w-full rounded-full border-2 border-white bg-[#1f9d6b] mk-pulse-g"></span>
            </span>
          </span>
          <span class="min-w-0">
            <span class="block truncate text-[13px] font-bold text-[#17161a]" data-role="name">
              {(@person.me? && gettext("You")) || @person.name}
            </span>
            <span
              class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
              data-role="role"
              title={@person[:permission] || nil}
            >
              <Components.site_label
                :if={@all_sites and @person.site}
                name={@person.site}
                class="mr-1"
              />
              {(@person.masked? &&
                  gettext("{$role} · last seen {$seen}", role: @person.role_text, seen: @person.seen)) ||
                @person.role_text}
            </span>
          </span>
        </span>
      </span>
      <span class={["flex flex-wrap gap-1", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Made")}</Components.card_label>
        <span class="flex flex-wrap gap-1">
          <span
            :for={chip <- made_chips(@person)}
            class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-[7px] py-0.5 text-[10.5px] font-semibold text-[#3a382f]"
          >
            {chip}
          </span>
        </span>
      </span>
      <span class={["block", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Runs started")}</Components.card_label>
        <span
          class={[
            "block text-[13.5px] font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}
          data-role="runs"
        >
          {Localized.number(@person.runs)}
        </span>
        <span class="mt-1 block h-1 w-full rounded-sm bg-[#f0efea]">
          <span class="block h-1 rounded-sm bg-[#8b87ea]" style={runs_width(@person.runs)}></span>
        </span>
      </span>
      <span class={["block", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Spend this month")}</Components.card_label>
        <span
          class={["block text-[11px] text-[#5c5a54]", Components.mono_font()]}
          data-testid="people-spend"
        >
          {Page.spend_text(@person.spend)}
        </span>
        <span
          :if={@person.spend}
          class="mt-[5px] block h-1.5 w-full rounded-[3px] bg-[#f0efea]"
        >
          <span
            data-role="budget-bar"
            class={[
              "block h-1.5 rounded-[3px]",
              (@person.spend.warn? && "bg-[#e0a23a]") || "bg-[#5b57d6]"
            ]}
            style={"width: #{@person.spend.pct}%"}
          ></span>
        </span>
      </span>
      <span class={[
        "flex flex-col gap-[3px] text-[11.5px] font-semibold text-[#5c5a54]",
        Components.card_mode(:cell)
      ]}>
        <Components.card_label>{gettext("Cards")}</Components.card_label>
        <span data-role="answered">{answered_text(@person)}</span>
        <span
          :if={@person.waiting > 0 or @person.approver?}
          class={[
            "font-bold",
            (@person.waiting > 0 && "text-[#8a5a00]") || "text-[#6f6d68]"
          ]}
          data-role="waiting"
        >
          {(@person.waiting > 0 &&
              gettext(
                ".input {$count :number}\n.match $count\none {{1 waiting}}\n* {{{$count} waiting}}",
                count: @person.waiting
              )) ||
            gettext("none waiting")}
        </span>
      </span>
    </.link>
    """
  end

  # The share of the most runs a person of the list started, which the page keeps on
  # `--people-max-runs`, so a new highest moves every bar with no row read again.
  defp runs_width(runs),
    do: "width: min(100%, calc(100% * #{runs} / var(--people-max-runs, #{max(runs, 1)})))"

  # A person whose roles send them no card still answers a card that names them (`user:<id>`).
  defp answered_text(%{approver?: true, answered: answered}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 answered}}\n* {{{$count} answered}}",
        count: answered
      )

  defp answered_text(%{waiting: waiting}) when waiting > 0, do: gettext("only cards naming them")
  defp answered_text(_row), do: gettext("cannot answer")

  defp made_chips(%{made: 0, notes: 0, bots: 0}), do: [gettext("nothing yet")]

  defp made_chips(person),
    do: for(kind <- [:made, :bots, :notes], person[kind] > 0, do: made_chip(kind, person[kind]))

  defp made_chip(:made, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  defp made_chip(:bots, count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 bot}}\n* {{{$count} bots}}",
        count: count
      )

  defp made_chip(:notes, count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 note}}\n* {{{$count} notes}}",
        count: count
      )

  defp empty_text(q) when is_binary(q),
    do: gettext("Nobody fits \"{$q}\". Try a first name, a last name or a role.", q: q)

  defp empty_text(_q), do: gettext("Nobody in this project has this kind of work.")
end
