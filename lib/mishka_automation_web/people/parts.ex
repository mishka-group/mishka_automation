# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Parts do
  @moduledoc """
  The blocks of People (#32) and one person (#62), as the design draws them: the numbers at the
  top, the table of people, the cards waiting on people, the bots, what a role allows; and for
  one person their numbers, roles, the cards they have to answer, what they made and what they
  did. Each press is an event of the page (`MishkaAutomationWeb.Live.Admin.Dashboard.People.Index`,
  `MishkaAutomationWeb.Live.Admin.Dashboard.People.Show`) or a link to a page that exists.

  Below 980px the table and the lists are cards (`MishkaAutomationWeb.Components.card_mode/1`),
  and the side column goes under the main one.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Decisions.Parts, as: DecisionParts
  alias MishkaAutomationWeb.People.{Page, Sample}

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @title "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]"
  @muted "text-xs font-medium text-[#6f6d68]"
  @b2 "mk-b2 inline-flex cursor-pointer items-center justify-center gap-[7px] rounded-[10px] border border-[#ecebe6] bg-white px-[13px] font-bold text-[#3a382f] no-underline"
  @link "whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
  @soft "rounded-xl border border-[#ecebe6] bg-[#faf9f6]"
  @grid "grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.25fr)_92px_minmax(0,1.05fr)_104px] items-center gap-3"
  @made_grid "grid grid-cols-[minmax(0,1.8fr)_120px_64px_150px_minmax(0,1fr)_80px] items-center gap-3"
  @role_grid "col-span-full grid grid-cols-subgrid items-center"

  @roles %{
    viewer: "bg-[#f2f1ec] text-[#5c5a54]",
    runner: "bg-[#eef1fb] text-[#3d55b8]",
    editor: "bg-[#f2f1fc] text-[#4f4bcc]",
    publisher: "bg-[#edf7f1] text-[#177a53]",
    owner: "bg-[#17161a] text-white"
  }

  @tiles %{
    l: "bg-[#eeedfb] text-[#4f4bcc]",
    b: "bg-[#eef1fb] text-[#3d55b8]",
    g: "bg-[#e9f6ef] text-[#177a53]",
    a: "bg-[#fbf0e3] text-[#8a5a00]",
    n: "bg-[#f2f1ec] text-[#5c5a54]"
  }

  @dots %{
    ok: "bg-[#1f9d6b]",
    warn: "bg-[#e0a23a]",
    info: "bg-[#6d69e6]",
    bad: "bg-[#c8546d]",
    mute: "bg-[#a8a5a0]"
  }

  defp card, do: @card
  defp title_class, do: @title
  defp muted, do: @muted
  defp b2(size), do: [@b2, size]
  defp grid, do: @grid
  defp made_grid, do: @made_grid
  defp role_grid, do: @role_grid
  defp soft, do: @soft
  defp link_class, do: @link

  @doc "The colours of a role's pill."
  @spec role_class(atom()) :: String.t()
  def role_class(role), do: Map.get(@roles, role, @roles.viewer)

  ## People: the top

  @doc "The five numbers at the top of People, each with its icon tile."
  attr(:stats, :map, required: true)

  def stats(assigns) do
    assigns =
      assign(assigns, :tiles, [
        %{
          key: "access",
          label: gettext("People with access"),
          value: assigns.stats.access,
          note: assigns.stats.where,
          icon: "users",
          tone: :l
        },
        %{
          key: "makers",
          label: gettext("Makers"),
          value: assigns.stats.makers,
          note: gettext("made a workflow"),
          icon: "edit",
          tone: :b
        },
        %{
          key: "approvers",
          label: gettext("Approvers"),
          value: assigns.stats.approvers,
          note: gettext("may answer a card"),
          icon: "checkc",
          tone: :g
        },
        %{
          key: "waiting",
          label: gettext("Cards waiting"),
          value: assigns.stats.waiting,
          note: waiting_note(assigns.stats),
          icon: "user",
          tone: :a
        },
        %{
          key: "bots",
          label: gettext("Bots as accounts"),
          value: Sample.bot_count(),
          note: gettext("each with an owner"),
          icon: "bot",
          tone: :n,
          sample: Sample.why(:bots)
        }
        | Enum.map(
            Map.get(assigns.stats, :extra, []),
            &Map.merge(%{note: nil, icon: "plus", tone: :n}, &1)
          )
      ])

    ~H"""
    <div
      class="grid grid-cols-5 gap-3.5 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2"
      data-testid="people-stats"
    >
      <div
        :for={tile <- @tiles}
        class={[card(), "flex items-center gap-3 px-4 py-3.5"]}
        data-testid={"people-stat-#{tile.key}"}
      >
        <span class={[
          "flex h-[38px] w-[38px] flex-none items-center justify-center rounded-[10px]",
          tile_class(tile.tone)
        ]}>
          <Components.glyph name={tile.icon} size={18} />
        </span>
        <div class="min-w-0">
          <div class="text-[10.5px] font-bold text-[#6f6d68]">{tile.label}</div>
          <div class={[
            "flex h-[26px] items-center gap-1.5 overflow-hidden text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}>
            <span class="mk-tick" id={"people-tick-#{tile.key}-#{tile.value}"} data-role="value">
              {tile.value}
            </span>
            <Components.sample_chip :if={tile[:sample]} title={tile.sample} />
          </div>
          <div class="text-[11px] font-medium text-[#6f6d68]" data-role="note">{tile.note}</div>
        </div>
      </div>
    </div>
    """
  end

  defp tile_class(tone), do: Map.get(@tiles, tone, @tiles.n)

  # "Cards waiting" counts the people the cards name; a full admin of Automation answers every
  # card, so they are said once, not counted.
  defp waiting_note(%{waiting: 0}), do: gettext("nothing waits")
  defp waiting_note(%{on: 0, full: full}) when full > 0, do: gettext("on every full admin")

  defp waiting_note(%{on: on, full: 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{on 1 person}}\n* {{on {$count} people}}",
        count: on
      )

  defp waiting_note(%{on: on}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{on 1 person and every full admin}}\n* {{on {$count} people and every full admin}}",
        count: on
      )

  ## People: the table

  @doc """
  The table of people: the search, the project and the kind, the head row, a page of rows
  (a stream) with "Show more", and what it shows while it reads, when nobody matches, or when its
  read failed (`failed?`, with Try again). Its foot counts the people once they are `loaded?`.
  """
  attr(:rows, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:total, :integer, required: true)
  attr(:matched, :integer, default: nil, doc: "how many people the words, project and kind keep")
  attr(:kind, :string, required: true)
  attr(:kinds, :map, required: true)
  attr(:q, :string, default: nil)
  attr(:project, :string, default: nil)
  attr(:projects, :list, required: true)
  attr(:loading?, :boolean, required: true)
  attr(:loaded?, :boolean, default: true)
  attr(:failed?, :boolean, default: false)
  attr(:more?, :boolean, required: true)
  attr(:user, :map, required: true)
  attr(:all_sites, :boolean, default: false)

  def table(assigns) do
    ~H"""
    <section
      class={[card(), "min-w-0 overflow-hidden", Components.card_mode(:sheet)]}
      data-testid="people-table"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3 max-[980px]:px-0">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("People")}</h2>
          <div class={["mt-[3px]", muted()]}>
            {(@all_sites && gettext("Everyone with a role in Automation on every site.")) ||
              gettext("Everyone with a role in Automation on this site.")}
          </div>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <div
            class={[
              "relative w-[200px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
              "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
              "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
            ]}
            data-testid="people-search"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="people-search-form"
              resource={MishkaAutomation.People.Search}
              current_user={@user}
              submit={:external}
              defaults={%{q: @q}}
            />
            <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
              <Components.glyph name="search" size={14} />
            </span>
          </div>
          <div
            class={[
              "relative w-[150px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden [&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0",
              "[&_input]:h-[34px] [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:text-xs [&_input]:font-semibold [&_input]:text-[#3a382f]",
              "[&_button]:min-h-[34px] [&_button]:rounded-[11px] [&_button]:text-xs [&_button]:font-semibold"
            ]}
            data-testid="people-project"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="people-project-form"
              resource={MishkaAutomation.People.ProjectPick}
              current_user={@user}
              submit={:external}
              defaults={%{project: @project || "all", projects: @projects}}
            />
          </div>
          <Components.segmented
            options={[
              %{value: "all", label: gettext("All"), count: @kinds["all"]},
              %{value: "makers", label: gettext("Makers"), count: @kinds["makers"]},
              %{value: "approvers", label: gettext("Approvers"), count: @kinds["approvers"]}
            ]}
            value={@kind}
            event="filter"
            param="filter"
            label={gettext("Kind of person")}
            testid="people-kind"
          />
        </div>
      </div>
      <div class={Components.card_mode(:frame)}>
        <div class={[
          grid(),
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
            class={[grid(), "border-b border-[#f0efea] px-5 py-[13px]"]}
          >
            <span class="mk-skel h-8 rounded-[7px]" style={"width: #{width}"}></span>
            <span class="mk-skel h-5 rounded-[7px]"></span>
            <span class="mk-skel h-[18px] rounded-[7px]"></span>
            <span class="mk-skel h-[18px] rounded-[7px]"></span>
            <span class="mk-skel h-[26px] rounded-[7px]"></span>
          </div>
        </div>
        <div id="people-rows" phx-update="stream" class={[@loading? && "opacity-60"]}>
          <.link
            :for={{dom_id, row} <- @rows}
            id={dom_id}
            navigate={Routes.person_path(row.id)}
            class={[
              grid(),
              "mk-row border-b border-[#f0efea] px-5 py-[11px] text-[#1b1a18] no-underline",
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="people-row"
            data-person={row.id}
          >
            <span class={["flex min-w-0 items-center gap-2.5", Components.card_mode(:cell)]}>
              <span class="flex min-w-0 items-center gap-2.5">
                <span class={[
                  "relative inline-flex h-8 w-8 flex-none items-center justify-center rounded-full text-[11px] font-extrabold",
                  DecisionParts.avatar_class(row.name)
                ]}>
                  {MishkaAutomation.People.initials(row.name)}
                  <span
                    :if={row.live?}
                    class="absolute -right-0.5 -bottom-0.5 h-[9px] w-[9px] rounded-full border-2 border-white bg-[#1f9d6b] mk-pulse-g"
                    title={gettext("active now")}
                  ></span>
                </span>
                <span class="min-w-0">
                  <span class="block truncate text-[13px] font-bold text-[#17161a]" data-role="name">
                    {(row.me? && gettext("You")) || row.name}
                  </span>
                  <span
                    class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
                    data-role="role"
                  >
                    <Components.site_label :if={@all_sites and row.site} name={row.site} class="mr-1" />
                    {(row.masked? &&
                        gettext("{$role} · last seen {$seen}", role: row.role_text, seen: row.seen)) ||
                      row.role_text}
                    <.permission_chip key={row[:permission]} />
                  </span>
                </span>
              </span>
            </span>
            <span class={["flex flex-wrap gap-1", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Made")}</Components.card_label>
              <span class="flex flex-wrap gap-1">
                <span
                  :for={chip <- made_chips(row)}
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
                {row.runs}
              </span>
              <span class="mt-1 block h-1 w-full rounded-sm bg-[#f0efea]">
                <span class="block h-1 rounded-sm bg-[#8b87ea]" style={"width: #{row.runs_pct}%"}></span>
              </span>
            </span>
            <span class={["block", Components.card_mode(:cell)]}>
              <Components.card_label>{gettext("Spend this month")}</Components.card_label>
              <span
                class={["block text-[11px] text-[#5c5a54]", Components.mono_font()]}
                data-testid="people-spend"
              >
                {Page.spend_text(row.spend)}
              </span>
              <span
                :if={row.spend}
                class="mt-[5px] block h-1.5 w-full rounded-[3px] bg-[#f0efea]"
              >
                <span
                  data-role="budget-bar"
                  class={[
                    "block h-1.5 rounded-[3px]",
                    (row.spend.warn? && "bg-[#e0a23a]") || "bg-[#5b57d6]"
                  ]}
                  style={"width: #{row.spend.pct}%"}
                ></span>
              </span>
            </span>
            <span class={[
              "flex flex-col gap-[3px] text-[11.5px] font-semibold text-[#5c5a54]",
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Cards")}</Components.card_label>
              <span data-role="answered">{answered_text(row)}</span>
              <span
                :if={row.waiting > 0 or row.approver?}
                class={[
                  "font-bold",
                  (row.waiting > 0 && "text-[#8a5a00]") || "text-[#6f6d68]"
                ]}
                data-role="waiting"
              >
                {(row.waiting > 0 &&
                    gettext(
                      ".input {$count :number}\n.match $count\none {{1 waiting}}\n* {{{$count} waiting}}",
                      count: row.waiting
                    )) ||
                  gettext("none waiting")}
              </span>
            </span>
          </.link>
        </div>
        <div :if={@failed?}>
          <Components.list_state
            status={:error}
            title={gettext("The people could not be read")}
            text={gettext("The server took too long. Nothing was changed.")}
            testid="people-error"
          >
            <:action>
              <button
                type="button"
                phx-click="retry"
                class={b2("h-9 text-xs")}
                data-testid="people-retry"
              >
                {gettext("Try again")}
              </button>
            </:action>
          </Components.list_state>
        </div>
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
                class={b2("h-9 text-xs")}
                data-testid="people-clear"
              >
                {gettext("Show everyone")}
              </button>
            </:action>
          </Components.list_state>
        </div>
      </div>
      <div class="flex flex-wrap items-center justify-between gap-2 px-5 py-[11px] max-[980px]:px-0">
        <span
          :if={@loaded? and !@failed?}
          class="text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="people-foot"
        >
          {foot_text(@shown, @matched, @total)}
        </span>
        <button
          :if={@more?}
          type="button"
          phx-click="more"
          class={b2("h-8 text-xs")}
          data-testid="people-more"
        >
          {gettext("Show more")}
        </button>
      </div>
    </section>
    """
  end

  defp foot_text(shown, matched, total) when is_integer(matched) and matched != total,
    do:
      gettext(
        "{$shown} of {$matched} match · {$total} people. Answered counts the last 7 days. Spend counts the runs a person started and the steps their own agent did. A person's limit is set by the owner.",
        shown: shown,
        matched: matched,
        total: total
      )

  defp foot_text(shown, _matched, total),
    do:
      gettext(
        "{$shown} of {$total} people. Answered counts the last 7 days. Spend counts the runs a person started and the steps their own agent did. A person's limit is set by the owner.",
        shown: shown,
        total: total
      )

  # A person whose roles send them no card still answers a card that names them (`user:<id>`).
  defp answered_text(%{approver?: true, answered: answered}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 answered}}\n* {{{$count} answered}}",
        count: answered
      )

  defp answered_text(%{waiting: waiting}) when waiting > 0, do: gettext("only cards naming them")
  defp answered_text(_row), do: gettext("cannot answer")

  # TODO: add the person's bots beside their workflows and notes once Automation has bots
  defp made_chips(%{made: 0, notes: 0}), do: [gettext("nothing yet")]

  defp made_chips(%{made: made, notes: notes}),
    do: if(made > 0, do: [workflows_chip(made)], else: []) ++ notes_chip(notes)

  defp workflows_chip(made),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: made
      )

  defp notes_chip(0), do: []

  defp notes_chip(notes),
    do: [
      gettext(
        ".input {$count :number}\n.match $count\none {{1 note}}\n* {{{$count} notes}}",
        count: notes
      )
    ]

  defp empty_text(q) when is_binary(q),
    do: gettext("Nobody fits \"{$q}\". Try a first name, a last name or a role.", q: q)

  defp empty_text(_q), do: gettext("Nobody in this project has this kind of work.")

  ## People: the side

  @doc """
  Waiting on people: each open card with the people who may answer it and its time left, the
  soonest to end first; past `shown` cards it links to the rest on Decisions. `total` is how
  many cards wait in all, `waits` the first of them.
  """
  attr(:waits, :list, required: true)
  attr(:total, :integer, default: nil)
  attr(:shown, :integer, default: 6)
  attr(:all_sites, :boolean, default: false)
  attr(:loading?, :boolean, default: false)

  def waits(assigns) do
    assigns = assign(assigns, :total, assigns.total || length(assigns.waits))

    ~H"""
    <section class={[card(), "p-5"]} data-testid="people-waits">
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>{gettext("Waiting on people")}</h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("Each card with the people who may answer it. Nothing runs while it waits.")}
          </div>
        </div>
        <span
          :if={@loading?}
          class="mk-skel h-[22px] w-16 flex-none rounded-[20px]"
          data-testid="people-waits-count-loading"
        ></span>
        <span
          :if={!@loading?}
          class={[
            "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
            (@total > 0 && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
          ]}
          data-testid="people-waits-count"
        >
          {gettext(".input {$count :number}\n.match $count\none {{1 card}}\n* {{{$count} cards}}",
            count: @total
          )}
        </span>
      </div>
      <div :if={@loading?} class="mt-3 flex flex-col gap-[7px]" data-testid="people-waits-loading">
        <span :for={_row <- 1..3} class="mk-skel block h-[42px] rounded-[11px]"></span>
      </div>
      <div :if={!@loading?} class="mt-3 flex flex-col gap-[7px]">
        <.link
          :for={wait <- Enum.take(@waits, @shown)}
          navigate={"/admin/dashboard/automation/decisions?card=" <> wait.id}
          class={[
            soft(),
            "mk-card mk-in grid grid-cols-[minmax(0,1fr)_auto_minmax(62px,auto)] items-center gap-2.5 px-3 py-[9px] text-inherit no-underline"
          ]}
          data-testid="people-wait"
        >
          <span class="min-w-0">
            <span class="block truncate text-[12.5px] font-bold text-[#17161a]">{wait.title}</span>
            <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
              <Components.site_label :if={@all_sites and wait.site} name={wait.site} class="mr-1" />
              {wait.from}
            </span>
          </span>
          <span class="flex items-center pl-[5px]">
            <span
              :for={person <- Enum.take(wait.who, 3)}
              title={person.name}
              class={[
                "-ml-[5px] inline-flex h-6 w-6 flex-none items-center justify-center rounded-full border-2 border-white text-[9.5px] font-extrabold",
                DecisionParts.avatar_class(person.name)
              ]}
            >
              {MishkaAutomation.People.initials(person.name)}
            </span>
            <span
              :if={length(wait.who) > 3}
              class="-ml-[5px] inline-flex h-6 min-w-6 items-center justify-center rounded-full border-2 border-white bg-[#f2f1ec] px-1 text-[9.5px] font-extrabold text-[#5c5a54]"
            >
              +{length(wait.who) - 3}
            </span>
          </span>
          <span class={[
            "text-right text-[11px] font-semibold",
            Components.mono_font(),
            (wait.hot? && "text-[#8a5a00]") || "text-[#5c5a54]"
          ]}>
            <DecisionParts.time_left
              :if={wait.until}
              id={"people-wait-left-" <> wait.id}
              until={wait.until}
              warn={DecisionParts.warn()}
              class="data-[warning]:text-[#8a5a00]"
            />
            <%= if !wait.until do %>
              —
            <% end %>
          </span>
        </.link>
        <.link
          :if={@total > @shown}
          navigate="/admin/dashboard/automation/decisions"
          class={[link_class(), "mt-1 self-start"]}
          data-testid="people-waits-more"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 more card in the decisions}}\n* {{{$count} more cards in the decisions}}",
            count: @total - @shown
          )}
        </.link>
        <div
          :if={@waits == []}
          class="flex flex-col items-center gap-1.5 px-3 py-[22px] text-center"
          data-testid="people-waits-empty"
        >
          <span class="flex h-9 w-9 items-center justify-center rounded-[10px] bg-[#edf7f1] text-[#177a53]">
            <Components.glyph name="checkc" size={18} />
          </span>
          <div class="text-[13px] font-bold text-[#17161a]">{gettext("Nobody is waited on")}</div>
          <div class={muted()}>{gettext("Every card is answered.")}</div>
        </div>
      </div>
    </section>
    """
  end

  @doc "Bots act as accounts: four sample bots with their owners."
  attr(:bots, :list, required: true)

  def bots(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="people-bots">
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font(), "flex items-center gap-2"]}>
            {gettext("Bots act as accounts")}
            <Components.sample_chip title={Sample.why(:bots)} />
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("A bot has its own account and an owner who answers for it.")}
          </div>
        </div>
        <span class={link_class()}>
          {gettext("All {$count} bots", count: Sample.bot_count())}
        </span>
      </div>
      <div class="mt-3 flex flex-col gap-[7px]">
        <div :for={bot <- @bots} class={[soft(), "flex items-center gap-2.5 px-3 py-[9px]"]}>
          <span class={[
            "flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] text-[10px] font-extrabold",
            tile_class(bot.tone)
          ]}>
            {bot.initials}
          </span>
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{bot.name}</span>
            <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">{bot.did}</span>
          </span>
          <span
            :if={bot.owner}
            title={gettext("Owner: {$name}", name: bot.owner.name)}
            class={[
              "inline-flex h-6 w-6 flex-none items-center justify-center rounded-full text-[9.5px] font-extrabold",
              DecisionParts.avatar_class(bot.owner.name)
            ]}
          >
            {MishkaAutomation.People.initials(bot.owner.name)}
          </span>
          <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>{bot.spend}</span>
        </div>
      </div>
    </section>
    """
  end

  @doc """
  What a role allows: the four roles, what each allows and how many people hold it; while the
  counts are read (`loading?`, each `count` nil) a placeholder stands in their place.
  """
  attr(:roles, :list, required: true)
  attr(:loading?, :boolean, default: false)

  def roles(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="people-roles">
      <h2 class={[title_class(), Components.space_font()]}>{gettext("What a role allows")}</h2>
      <div class={["mt-[3px]", muted()]}>
        {gettext("A role is given for one project. A person can have a different role in each.")}
      </div>
      <div class="mt-3 flex flex-col gap-1.5">
        <div
          :for={role <- @roles}
          class={[soft(), "flex items-start gap-2.5 px-[11px] py-2"]}
          data-testid={"people-role-#{role.key}"}
        >
          <span class={[
            "inline-flex min-w-[62px] flex-none items-center justify-center whitespace-nowrap rounded-[20px] px-[9px] py-0.5 text-[10.5px] font-bold",
            role_class(role.key)
          ]}>
            {role.name}
          </span>
          <span class="text-xs font-semibold text-[#3a382f]">{role.text}</span>
          <span
            :if={is_integer(role.count)}
            class={["ml-auto flex-none text-[10.5px] text-[#5c5a54]", Components.mono_font()]}
            data-role="count"
          >
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
              count: role.count
            )}
          </span>
          <span
            :if={@loading?}
            class="mk-skel ml-auto h-3.5 w-14 flex-none rounded-[6px]"
            data-role="count-loading"
          ></span>
        </div>
      </div>
      <div class="mt-2.5 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Answering a card is given on top of a role, person by person. Raising a level is for a full admin of Automation, and for a publisher given how far they may raise."
        )}
      </div>
    </section>
    """
  end

  ## One person

  @doc "The red line of a person removed from Automation, with Give the roles back."
  attr(:name, :string, required: true)

  def gone(assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-3"
      data-testid="person-gone"
    >
      <span class="h-2 w-2 flex-none rounded-full bg-[#c8546d]"></span>
      <span class="flex-[1_1_320px] text-[12.5px] font-semibold text-[#3a382f]">
        {gettext(
          "{$name} has no role in Automation any more. What they made stays, and it now belongs to the first publisher of each project.",
          name: @name
        )}
      </span>
      <button
        type="button"
        phx-click="give_back"
        class={b2("h-8 text-xs")}
        data-testid="person-give-back"
      >
        <Components.glyph name="undo" size={13} />
        {gettext("Give the roles back")}
      </button>
    </section>
    """
  end

  @doc "The five numbers of one person, each on its own tint."
  attr(:tiles, :list, required: true)

  def person_stats(assigns) do
    ~H"""
    <div
      class="grid grid-cols-5 gap-3 max-[1100px]:grid-cols-3 max-[640px]:grid-cols-2"
      data-testid="person-stats"
    >
      <div
        :for={tile <- @tiles}
        class={["rounded-[14px] px-3.5 py-3", tile.class]}
        data-testid={"person-stat-#{tile.key}"}
      >
        <div class="flex items-center gap-1.5 text-[10.5px] font-bold">
          {tile.label}
          <Components.sample_chip :if={tile[:sample]} title={tile.sample} />
        </div>
        <div class={[
          "mt-[3px] text-xl font-semibold tracking-[-0.02em] text-[#17161a]",
          Components.space_font()
        ]}>
          <span data-role="value">{tile.value}</span>
        </div>
        <div class="text-[11px] font-medium text-[#6f6d68]">{tile.note}</div>
      </div>
    </div>
    """
  end

  @doc """
  What the person may do: their role in each project with Edit, and what they may do on top. A
  person who holds all of Automation has a first row that says what gives it (`full`, from
  `MishkaAutomationWeb.People.Page.full_words/1`): a master has every role on every site and no
  Edit; a full admin of the site in the CMS is changed on the CMS's Users page; a holder of
  Automation's own permission has Edit (`full_access`), turned off with why when the reader may
  not change it (`full_edit`).
  """
  attr(:person, :map, required: true)
  attr(:extras, :list, required: true)
  attr(:may_manage?, :boolean, required: true)
  attr(:may_add?, :boolean, default: true, doc: "whether Add a role is offered")

  attr(:full_edit, :any,
    default: :ok,
    doc: "`:ok`, or `{:error, sentence}` when the reader may not change the person's permissions"
  )

  def roles_card(assigns) do
    assigns = assign(assigns, :first, first(assigns.person))

    ~H"""
    <section class={[card(), "@container overflow-hidden"]} data-testid="person-roles">
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("What {$name} may do", name: @first)}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("A role is given for one project and takes effect at once.")}
          </div>
        </div>
        <button
          :if={@may_manage? and @may_add?}
          type="button"
          phx-click="add_role"
          class={b2("h-8 text-xs")}
          data-testid="person-add-role-small"
        >
          <Components.glyph name="plus" size={13} stroke="2.2" />
          {gettext("Add a role")}
        </button>
      </div>
      <div class="grid grid-cols-[minmax(0,0.9fr)_100px_minmax(0,2fr)_max-content] gap-x-3 @max-[620px]:block">
        <div class={[
          role_grid(),
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54] @max-[620px]:hidden"
        ]}>
          <span>{gettext("Project")}</span>
          <span>{gettext("Role")}</span>
          <span>{gettext("It allows")}</span>
          <span></span>
        </div>
        <div
          :for={role <- role_rows(@person)}
          class={[
            role_grid(),
            "mk-row border-b border-[#f0efea] px-5 py-2.5 @max-[620px]:grid-cols-[minmax(0,1fr)_auto] @max-[620px]:gap-x-3 @max-[620px]:gap-y-1"
          ]}
          data-testid="person-role"
          data-project={role.project_id}
        >
          <span class="min-w-0 text-[12.5px] font-bold text-[#17161a]">
            {role.project}
            <span
              :if={role[:site]}
              class="block truncate text-[11px] font-medium text-[#6f6d68]"
              data-role="site"
            >
              {role.site}
            </span>
          </span>
          <span>
            <span class={[
              "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-0.5 text-[10.5px] font-bold",
              role_class(role.key)
            ]}>
              {role.name}
            </span>
          </span>
          <span class="min-w-0 text-xs font-medium text-[#6f6d68] @max-[620px]:col-span-full">
            {role.text}
            <.permission_chip key={role[:permission]} />
            <span :if={role[:quiet?]} class="font-semibold text-[#8a5a00]" data-role="no-cards">
              {gettext("Cards of this project reach them only when a card names them.")}
            </span>
          </span>
          <span class="flex shrink-0 flex-col items-end gap-1 whitespace-nowrap @max-[620px]:col-start-2 @max-[620px]:row-start-1">
            <button
              :if={@may_manage? and role.key != :owner}
              type="button"
              phx-click="edit_role"
              phx-value-id={role.id}
              class={b2("h-7 px-2.5 text-[11.5px]")}
              data-testid="person-role-edit"
            >
              {gettext("Edit")}
            </button>
            <button
              :if={@may_manage? and role.key != :owner}
              type="button"
              phx-click="remove_role"
              phx-value-id={role.id}
              class={b2("h-7 px-2.5 text-[11.5px]")}
              data-testid="person-role-remove"
            >
              {gettext("Take this role away")}
            </button>
            <button
              :if={role[:full] == :automation}
              type="button"
              phx-click="full_access"
              disabled={@full_edit != :ok}
              title={full_reason(@full_edit)}
              class={[
                b2("h-7 px-2.5 text-[11.5px]"),
                @full_edit != :ok && "cursor-not-allowed opacity-50"
              ]}
              data-testid="person-full-edit"
            >
              {gettext("Edit")}
            </button>
            <.link
              :if={role[:full] == :cms}
              navigate={Routes.cms_users_path()}
              class={b2("h-7 shrink-0 whitespace-nowrap px-2.5 text-[11.5px]")}
              data-testid="person-full-users"
            >
              {gettext("CMS users")}
            </.link>
          </span>
          <span
            :if={role[:full] == :automation and @full_edit != :ok}
            class="col-span-full text-[11px] font-medium text-[#6f6d68]"
            data-testid="person-full-why"
          >
            {full_reason(@full_edit)}
          </span>
        </div>
      </div>
      <div
        :if={role_rows(@person) == []}
        class="flex flex-col items-center gap-1.5 px-5 py-[26px] text-center"
        data-testid="person-no-roles"
      >
        <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("No role")}</div>
        <div class={muted()}>
          {(@person.removed? && gettext("They were removed from Automation.")) ||
            gettext("This person has no role in a project, so no card of a project is sent to them.")}
        </div>
      </div>
      <div class="px-5 py-3">
        <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("On top of the roles")}</div>
        <div class="mt-1.5 flex flex-wrap gap-1.5" data-testid="person-extras">
          <Components.chip :for={extra <- @extras}>{extra}</Components.chip>
          <span :if={@extras == []} class={muted()}>{gettext("Nothing more.")}</span>
        </div>
      </div>
    </section>
    """
  end

  @doc "A CMS permission as a small muted code chip beside the business words, nothing for nil."
  attr(:key, :any, required: true)

  def permission_chip(%{key: key} = assigns) when is_binary(key) do
    ~H"""
    <code
      class="ml-1 inline-block max-w-full whitespace-normal rounded-md bg-[#f4f3ef] px-1.5 py-px align-middle font-mono [overflow-wrap:anywhere] text-[10.5px] font-semibold text-[#6f6d68]"
      data-role="permission"
    >{@key}</code>
    """
  end

  def permission_chip(assigns), do: ~H""

  defp role_rows(%{removed?: true}), do: []

  defp role_rows(%{owner?: true} = person) do
    {key, name, text, permission} = full_row(person.full)

    [
      %{
        id: "owner",
        project_id: nil,
        project: gettext("Every project"),
        key: :owner,
        full: key,
        name: name,
        text: text,
        permission: permission
      }
      | member_rows(person)
    ]
  end

  defp role_rows(person), do: member_rows(person)

  defp full_row(:master),
    do:
      {:master, gettext("Master"),
       gettext("A master has every role on every site. It is not changed here."), nil}

  defp full_row({:cms, permission}),
    do:
      {:cms, gettext("Full admin"),
       gettext(
         "Full admin of the site: every part of Automation. Changed in the CMS Users page."
       ), permission}

  defp full_row({:automation, names}),
    do:
      {:automation, gettext("Full access"),
       gettext("Every part of Automation in every project, and raising levels."),
       Enum.join(names, ", ")}

  defp full_row(_other),
    do: {nil, gettext("Full access"), gettext("Every part of Automation in every project."), nil}

  defp full_reason({:error, reason}), do: reason
  defp full_reason(_ok), do: nil

  # A master's roles, or roles on more than one site, name each one's site: a project's name
  # alone can be the same on many sites.
  defp member_rows(person) do
    sited? =
      is_nil(person.site_id) or
        Enum.count_until(Enum.uniq_by(person.roles, & &1.site_id), 2) == 2

    for member <- person.roles do
      %{
        id: member.id,
        project_id: member.project_id,
        site: sited? && Page.site_name(member.site_id),
        project: member.project || gettext("A project"),
        key: member.role,
        name: Page.role_name(member.role),
        text: Page.role_text(member.role),
        quiet?: not MishkaAutomation.People.Roster.answers?(member)
      }
    end
  end

  @doc "Has to answer: the cards waiting for the person, a page at a time."
  attr(:cards, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:more?, :boolean, required: true)
  attr(:loading?, :boolean, required: true)

  attr(:failed, :string,
    default: nil,
    doc: "the read that failed (its `panel_retry` key), nil while it reads or once it is read"
  )

  attr(:person, :map, required: true)
  attr(:answer_time, :any, default: nil)

  def has_to_answer(assigns) do
    assigns = assign(assigns, :first, first(assigns.person))

    ~H"""
    <section
      id="person-cards"
      tabindex="-1"
      aria-labelledby="person-cards-title"
      class={[card(), "scroll-mt-16 p-5 outline-none"]}
      data-testid="person-cards"
    >
      <div class="flex items-center justify-between gap-2.5">
        <div>
          <h2 id="person-cards-title" class={[title_class(), Components.space_font()]}>
            {gettext("Has to answer")}
          </h2>
          <div class={["mt-[3px]", muted()]}>{cards_sub(@person, @shown, @answer_time)}</div>
        </div>
        <.link
          navigate={deck_path(@person)}
          class={link_class()}
          data-testid="person-open-deck"
        >
          {(@person.me? && gettext("Open your deck")) || gettext("Open the decisions")}
        </.link>
      </div>
      <div class="mt-3 flex flex-col gap-[7px]" id="person-card-list" phx-update="stream">
        <.link
          :for={{dom_id, card} <- @cards}
          id={dom_id}
          navigate={"/admin/dashboard/automation/decisions?card=" <> card.id}
          class="mk-card mk-in flex items-center gap-2.5 rounded-xl border border-[#f0e1b8] bg-[#fffaf0] px-3 py-[9px] text-inherit no-underline"
          data-testid="person-card"
        >
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{card.title}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{card.from}</span>
          </span>
          <span
            :if={card.until}
            class={[
              "whitespace-nowrap text-[11px] font-semibold text-[#8a5a00]",
              Components.mono_font()
            ]}
          >
            <DecisionParts.time_left
              id={"person-card-left-" <> card.id}
              until={card.until}
              text={gettext("{$time} left", time: "%{left}")}
            />
          </span>
        </.link>
      </div>
      <div :if={@loading? and @shown == 0} class="flex flex-col gap-[7px]">
        <div :for={_ <- 1..2} class="mk-skel h-[52px] rounded-xl"></div>
      </div>
      <.read_failed :if={@failed} panel="cards" key={@failed} />
      <div
        :if={!@loading? and !@failed and @shown == 0}
        class="py-1 text-xs font-medium text-[#6f6d68]"
        data-testid="person-no-cards"
      >
        {(@person.approver? && gettext("Nothing waits for {$name}.", name: @first)) ||
          gettext("No role sends cards to {$name}. Turn it on in a role.", name: @first)}
      </div>
      <button
        :if={@more? and !@failed}
        type="button"
        phx-click="cards_more"
        class={b2("mt-2.5 h-8 text-xs")}
        data-testid="person-cards-more"
      >
        {gettext("Show more")}
      </button>
    </section>
    """
  end

  # The reader's own cards are their deck (`mine`); another person's deck is theirs alone to open,
  # so the link opens the decisions and each card above opens itself.
  defp deck_path(%{me?: true}), do: "/admin/dashboard/automation/decisions?mine=1"
  defp deck_path(_person), do: "/admin/dashboard/automation/decisions"

  defp cards_sub(%{approver?: false}, 0, _time),
    do: gettext("No role sends them cards. Only a card that names them reaches them.")

  defp cards_sub(%{approver?: false}, _shown, _time),
    do: gettext("No role sends them cards. These cards name them.")

  defp cards_sub(_person, shown, _time) when shown > 0,
    do: gettext("Nothing runs while a card waits. The first answer counts.")

  defp cards_sub(_person, _shown, nil), do: gettext("No card answered in the last 30 days.")

  defp cards_sub(_person, _shown, seconds),
    do: gettext("Usual answer time: {$time}.", time: Page.duration(seconds))

  @doc """
  Usage this month (`MishkaAutomationWeb.People.Page.usage/3`): what the person spent against
  their budget, the three tiles and their last 14 days. Nothing for a reader who may not read
  usage. Its Change opens the budget form of Trust and budgets for the person (#267), shown when
  `person_id` is given.
  """
  attr(:usage, :map, default: nil)
  attr(:person_id, :string, default: nil)

  def usage(%{usage: nil} = assigns), do: ~H""

  def usage(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="person-usage">
      <div class="flex items-center justify-between gap-2.5">
        <h2 class={[title_class(), Components.space_font(), "flex items-center gap-2"]}>
          {gettext("Usage this month")}
        </h2>
        <.link
          :if={@person_id}
          navigate={MishkaAutomationWeb.Trust.Budgets.Form.path(person: @person_id)}
          class="text-xs font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="person-usage-change"
        >
          {gettext("Change")}
        </.link>
      </div>
      <div class="mt-3 flex items-baseline gap-2">
        <span class={[
          "text-[26px] font-semibold tracking-[-0.02em] text-[#17161a]",
          Components.space_font()
        ]}>
          {Words.cost(@usage.spend.spent, @usage.spend.unpriced_calls)}
        </span>
        <span class="text-[13px] font-semibold text-[#5c5a54]" data-testid="person-usage-of">
          {of_this_month(@usage.spend)}
        </span>
      </div>
      <div class="mt-2.5 h-2 overflow-hidden rounded bg-[#f0efea]">
        <div
          data-role="budget-bar"
          class={[
            "h-full rounded",
            (@usage.spend.warn? && "bg-[#e0a23a]") || "bg-[#5b57d6]"
          ]}
          style={"width: #{@usage.spend.pct}%"}
        >
        </div>
      </div>
      <div class="mt-[7px] text-[11.5px] font-medium text-[#6f6d68]" data-testid="person-usage-limit">
        {@usage.limit}
      </div>
      <div class="mt-3 grid grid-cols-3 gap-2">
        <div
          :for={tile <- @usage.tiles}
          class={[soft(), "px-[11px] py-[9px]"]}
          data-testid="person-usage-tile"
        >
          <div class={[
            "text-base font-semibold tracking-[-0.02em] text-[#17161a]",
            Components.space_font()
          ]}>
            {tile.value}
          </div>
          <div class="text-[11px] font-medium text-[#6f6d68]">{tile.label}</div>
        </div>
      </div>
      <div class="mt-3 flex h-[52px] items-end gap-1 border-b border-[#ecebe6]">
        <span
          :for={{height, index} <- Enum.with_index(@usage.days)}
          class={[
            "flex-1 rounded-t-[3px]",
            (index == length(@usage.days) - 1 && "bg-[#6d69e6]") || "bg-[#b9b6f2]"
          ]}
          style={"height: #{height}px"}
          data-role="day"
        ></span>
      </div>
      <div class={[
        "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]",
        Components.mono_font()
      ]}>
        <span data-testid="person-usage-first">{@usage.first}</span>
        <span>{gettext("today")}</span>
      </div>
    </section>
    """
  end

  defp of_this_month(%{cap: nil}), do: gettext("this month, no limit set")

  defp of_this_month(%{cap: cap}),
    do: gettext("of {$cap} this month", cap: SpendPage.money(cap))

  @doc "Own agent (a sample until coding agents pair machines)."
  attr(:agent, :string, default: nil)

  def agent(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="person-agent">
      <h2 class={[title_class(), Components.space_font(), "flex items-center gap-2"]}>
        {gettext("Own agent")}
        <Components.sample_chip title={Sample.why(:agent)} />
      </h2>
      <div :if={@agent} class={[soft(), "mt-2.5 flex items-center gap-[11px] px-3 py-2.5"]}>
        <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#eeedfb] text-[#4f4bcc]">
          <Components.glyph name="laptop" size={17} />
        </span>
        <span class="min-w-0 flex-auto">
          <span class="block text-[12.5px] font-bold text-[#17161a]">{@agent}</span>
          <span class="block text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              ~s(A paired machine. Steps set to "my own agent" run there, under this person's plan.)
            )}
          </span>
        </span>
      </div>
      <div :if={!@agent} class={["mt-2", muted()]}>
        {gettext("No machine is paired. Every AI step of their runs uses the models of the site.")}
      </div>
    </section>
    """
  end

  @doc "Bots they answer for (a sample until Automation has bots)."
  attr(:bots, :list, required: true)

  def bots_of(assigns) do
    ~H"""
    <section class={[card(), "p-5"]} data-testid="person-bots">
      <div class="flex items-center justify-between gap-2.5">
        <h2 class={[title_class(), Components.space_font(), "flex items-center gap-2"]}>
          {gettext("Bots they answer for")}
          <Components.sample_chip title={Sample.why(:bots)} />
        </h2>
      </div>
      <div class="mt-2.5 flex flex-col gap-1.5">
        <div :for={bot <- @bots} class={[soft(), "flex items-center gap-2.5 px-[11px] py-2"]}>
          <span class={[
            "flex h-7 w-7 flex-none items-center justify-center rounded-[9px] text-[9.5px] font-extrabold",
            tile_class(bot.tone)
          ]}>
            {bot.initials}
          </span>
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{bot.name}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{bot.team}</span>
          </span>
          <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>{bot.spend}</span>
        </div>
        <div :if={@bots == []} class="py-1 text-xs font-medium text-[#6f6d68]">
          {gettext("No bot. A bot gets an owner when it is made.")}
        </div>
      </div>
    </section>
    """
  end

  @doc "Made by them: the workflows the person owns, a page at a time."
  attr(:workflows, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:total, :integer, required: true)
  attr(:more?, :boolean, required: true)
  attr(:loading?, :boolean, required: true)

  attr(:failed, :string,
    default: nil,
    doc: "the read that failed (its `panel_retry` key), nil while it reads or once it is read"
  )

  attr(:owned, :integer,
    default: 0,
    doc: "how many workflows they own, the ones the reader may not see included"
  )

  attr(:person, :map, required: true)

  def made(assigns) do
    assigns = assign(assigns, :first, first(assigns.person))

    ~H"""
    <section
      class={[card(), "overflow-hidden", Components.card_mode(:sheet)]}
      data-testid="person-made"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3 max-[980px]:px-0">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("Made by {$name}", name: @first)}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {(@total > 0 && gettext("Workflows. Press one to open it.")) || gettext("Nothing yet.")}
          </div>
        </div>
        <.link
          navigate={Routes.workflows_path() <> "?" <> URI.encode_query(%{"owner" => @person.id})}
          class={b2("h-9 text-xs")}
          data-testid="person-all-workflows"
        >
          {gettext("All their workflows")}
        </.link>
      </div>
      <div class={Components.card_mode(:frame)}>
        <div class={[
          made_grid(),
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("What")}</span>
          <span>{gettext("Kind")}</span>
          <span>{gettext("Level")}</span>
          <span>{gettext("State")}</span>
          <span>{gettext("Now")}</span>
          <span class="text-right">{gettext("Runs")}</span>
        </div>
        <div id="person-made-rows" phx-update="stream">
          <.link
            :for={{dom_id, workflow} <- @workflows}
            id={dom_id}
            navigate={Routes.workflow_path(workflow.id)}
            class={[
              made_grid(),
              "mk-row border-b border-[#f0efea] px-5 py-[11px] text-inherit no-underline",
              Components.card_mode(:row),
              "max-[980px]:bg-white"
            ]}
            data-testid="person-made-row"
          >
            <span class={["min-w-0", Components.card_mode(:cell), Components.card_mode(:wide)]}>
              <span class="block truncate text-[13px] font-bold text-[#17161a]">{workflow.name}</span>
              <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                {workflow.sub}
              </span>
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("Kind")}</Components.card_label>
              <Components.chip>{gettext("Workflow")}</Components.chip>
            </span>
            <span class={[
              "text-[11px] font-semibold text-[#5c5a54]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Level")}</Components.card_label>
              {"L#{workflow.level}"}
            </span>
            <span class={Components.card_mode(:cell)}>
              <Components.card_label>{gettext("State")}</Components.card_label>
              <Components.pill entry={Design.workflow_state(workflow.state)} />
            </span>
            <span class={[
              "truncate text-xs font-medium text-[#6f6d68]",
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Now")}</Components.card_label>
              {workflow.now}
            </span>
            <span class={[
              "text-right text-[11px] text-[#5c5a54]",
              Components.mono_font(),
              Components.card_mode(:cell)
            ]}>
              <Components.card_label>{gettext("Runs")}</Components.card_label>
              {workflow.runs}
            </span>
          </.link>
        </div>
        <div :if={@loading? and @shown == 0}>
          <Components.list_state status={:loading} rows={3} />
        </div>
        <.read_failed :if={@failed} panel="made" key={@failed} />
        <div
          :if={!@loading? and !@failed and @shown == 0}
          class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
          data-testid="person-made-empty"
        >
          <div class="text-sm font-bold text-[#17161a]">{gettext("Nothing made yet")}</div>
          <div class={muted()}>
            {(@person.me? && gettext("You have not made a workflow yet.")) ||
              gettext("{$name} has not made a workflow, or none you may see.", name: @first)}
          </div>
        </div>
      </div>
      <div class="flex flex-wrap items-center gap-2 px-5 py-3 max-[980px]:px-0">
        <span class={muted()} data-testid="person-made-foot">
          {made_foot(@shown, @total, @owned)}
        </span>
        <button
          :if={@more? and !@failed}
          type="button"
          phx-click="made_more"
          class={b2("h-8 text-xs")}
          data-testid="person-made-more"
        >
          {gettext("Show more")}
        </button>
      </div>
    </section>
    """
  end

  defp made_foot(0, _total, _owned), do: ""

  defp made_foot(shown, total, owned) when total < owned,
    do:
      gettext("{$shown} of the {$total} you may see. They own {$owned}.",
        shown: shown,
        total: total,
        owned: owned
      )

  defp made_foot(shown, total, _owned) when shown < total,
    do: gettext("{$shown} of {$total} workflows are shown here.", shown: shown, total: total)

  defp made_foot(_shown, _total, _owned), do: gettext("Everything they made is shown.")

  @doc "What they did: cards answered, levels changed, versions published and runs started."
  attr(:entries, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:more?, :boolean, required: true)
  attr(:loading?, :boolean, required: true)

  attr(:failed, :string,
    default: nil,
    doc: "the read that failed (its `panel_retry` key), nil while it reads or once it is read"
  )

  attr(:kind, :string, required: true)
  attr(:counts, :map, required: true)
  attr(:person, :map, required: true)

  def activity(assigns) do
    assigns = assign(assigns, :first, first(assigns.person))

    ~H"""
    <section class={[card(), "p-5"]} data-testid="person-activity">
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <div>
          <h2 class={[title_class(), Components.space_font()]}>
            {gettext("What {$name} did", name: @first)}
          </h2>
          <div class={["mt-[3px]", muted()]}>
            {gettext("Automation's own records of the last 30 days. The counts are of the same days.")}
          </div>
        </div>
        <Components.segmented
          options={[
            %{value: "all", label: gettext("All"), count: @counts["all"]},
            %{value: "card", label: gettext("Cards"), count: @counts["card"]},
            %{value: "change", label: gettext("Changes"), count: @counts["change"]},
            %{value: "run", label: gettext("Runs"), count: @counts["run"]}
          ]}
          value={@kind}
          event="act"
          param="act"
          label={gettext("Kind of entry")}
          testid="person-act"
        />
      </div>
      <div
        class={["mt-3.5 flex flex-col gap-2", @loading? && "opacity-60"]}
        id="person-acts"
        phx-update="stream"
      >
        <button
          :for={{dom_id, entry} <- @entries}
          id={dom_id}
          type="button"
          phx-click="open_entry"
          phx-value-id={entry.id}
          class={[
            soft(),
            "mk-card flex w-full cursor-pointer items-start gap-2.5 px-3 py-2.5 text-left text-[#1b1a18]"
          ]}
          data-testid="person-act-entry"
          data-kind={entry.kind}
        >
          <span class={["mt-[5px] h-2 w-2 flex-none rounded-full", dot_class(entry.tone)]}></span>
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{entry.text}</span>
            <span :if={entry.note} class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
              {entry.note}
            </span>
          </span>
          <span class="inline-flex flex-none items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-[#faf9f6] px-[7px] py-px text-[10px] font-semibold text-[#3a382f]">
            {kind_word(entry.kind)}
          </span>
          <span class={["whitespace-nowrap text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
            {entry.when}
          </span>
        </button>
      </div>
      <div :if={@loading? and @shown == 0} class="flex flex-col gap-2">
        <div :for={_ <- 1..3} class="mk-skel h-[42px] rounded-xl"></div>
      </div>
      <.read_failed :if={@failed} panel="acts" key={@failed} />
      <div
        :if={!@loading? and !@failed and @shown == 0}
        class="flex flex-col items-center gap-1.5 px-5 py-[26px] text-center"
        data-testid="person-no-acts"
      >
        <div class="text-[13.5px] font-bold text-[#17161a]">{gettext("Nothing of this kind")}</div>
        <div class={muted()}>{gettext("This person has no such entry yet.")}</div>
      </div>
      <button
        :if={@more? and !@failed}
        type="button"
        phx-click="acts_more"
        class={b2("mt-2.5 h-8 text-xs")}
        data-testid="person-acts-more"
      >
        {gettext("Show more")}
      </button>
    </section>
    """
  end

  # A panel of the person's page whose read failed: says so, with Try again (`panel_retry` and the
  # read's `key`), in place of its empty text.
  attr(:panel, :string, required: true)
  attr(:key, :string, required: true)

  defp read_failed(assigns) do
    ~H"""
    <Components.list_state
      status={:error}
      title={gettext("This part could not be read")}
      text={gettext("Nothing was changed. Try again in a moment.")}
      testid={"person-" <> @panel <> "-error"}
    >
      <:action>
        <button
          type="button"
          phx-click="panel_retry"
          phx-value-key={@key}
          class={b2("h-9 text-xs")}
          data-testid={"person-" <> @panel <> "-retry"}
        >
          {gettext("Try again")}
        </button>
      </:action>
    </Components.list_state>
    """
  end

  @doc "The word of an activity entry's kind."
  @spec kind_word(String.t()) :: String.t()
  def kind_word("card"), do: gettext("decision")
  def kind_word("change"), do: gettext("change")
  def kind_word(_run), do: gettext("run")

  defp dot_class(tone), do: Map.get(@dots, tone, @dots.mute)

  @doc "The first word of a person's name, or You for the reader."
  @spec first(map()) :: String.t()
  def first(%{me?: true}), do: gettext("you")
  def first(%{name: name}), do: name |> String.split(" ") |> List.first()
end
