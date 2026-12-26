# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotTeamRows do
  @moduledoc """
  The teams on the Bots page (#38, design board Bots), the template of `MishkaAutomation.BotTeam`'s table
  (`MishkaAutomation.Resources.Fragments.BotTeamAdmin`): a card each, four in a row, with its job, its lead, where it stands,
  its open mail and what it spent of its budget. A press opens its page.

  ## Test ids

  `team-card` (with `data-team`, `data-state`), `teams-loading`, `teams-error`, `teams-empty`, `teams-more`; in a card
  the `data-role`s `name`, `lead`, `bots`, `mail`, `budget`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.Bots.{Parts, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :bot_team_rows

  @impl true
  def label, do: gettext("Teams")

  @impl true
  def icon, do: "hero-user-group"

  @impl true
  def description, do: gettext("One card a team, with what it does now")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <Components.list_state
        :if={@loading? and @shown == 0}
        status={:loading}
        testid="teams-loading"
      />
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={[
          "grid grid-cols-4 gap-3 max-[1180px]:grid-cols-3 max-[980px]:grid-cols-2 max-[640px]:grid-cols-1",
          @loading? && "opacity-60"
        ]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <Components.list_state
        :if={@failed?}
        status={:error}
        title={gettext("The teams could not be read")}
        text={gettext("Nothing was changed. Load the page again in a moment.")}
        testid="teams-error"
      />
      <Components.list_state
        :if={!@loading? and !@failed? and @shown == 0}
        status={:empty}
        title={gettext("No team yet")}
        text={
          gettext("A bot on its own is fine for one job. Make a team when several bots share one.")
        }
        testid="teams-empty"
      />
      <div :if={@more?} class="flex justify-center py-3" data-testid="teams-more">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show 12 more")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    team = assigns.record

    assigns =
      assigns
      |> assign(:numbers, team.numbers)
      |> assign(:stands, Page.team_state(team))
      |> assign(:new?, TableTemplate.just_arrived?(team))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(team, assigns.state))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.team_path(@record.id)}
      class={[
        "mk-card flex min-w-0 flex-col gap-2.5 rounded-[14px] border border-[#ecebe6] bg-white p-3.5 text-inherit no-underline",
        @new? && "mk-new"
      ]}
      data-testid="team-card"
      data-team={@record.id}
      data-state={@stands}
    >
      <span class="flex items-center gap-2">
        <span class="flex h-8 w-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]">
          <Components.glyph name="users" size={16} />
        </span>
        <span
          class="min-w-0 flex-auto truncate text-[13.5px] font-bold text-[#17161a]"
          data-role="name"
        >
          {@record.name}
        </span>
        <Components.pill entry={Words.team(@stands)} />
      </span>
      <Components.site_label :if={@site} name={@site} />
      <span class="line-clamp-2 min-h-[34px] text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
        {@record.job}
      </span>
      <span class="flex flex-wrap items-center gap-1.5 text-[11.5px] font-semibold text-[#3a382f]">
        <Components.level_pill level={@record.level} />
        <span data-role="bots">{Words.bots(@numbers.bots)}</span>
        <span class="text-[#6f6d68]" data-role="lead">
          {(@record.lead && gettext("led by {$name}", name: @record.lead.name)) ||
            gettext("no lead yet")}
        </span>
      </span>
      <Parts.budget_bar budget={List.first(@numbers.budgets)} />
      <span
        class="mt-auto border-t border-[#f0efea] pt-2 text-[11.5px] font-medium text-[#6f6d68]"
        data-role="mail"
      >
        {Words.holds(@numbers.mail)}
      </span>
    </.link>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="teams-loading" />
    """
  end
end
