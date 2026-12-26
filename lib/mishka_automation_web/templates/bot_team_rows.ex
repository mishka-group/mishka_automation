# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotTeamRows do
  @moduledoc """
  The teams on the Bots page (#38, design board Bots), the template of `MishkaAutomation.BotTeam`'s table
  (`MishkaAutomation.Resources.Fragments.BotTeamAdmin`): a card each, four in a row, with its project, its job, its bots and what each does now,
  its level, what it did today, what it spent of its budget and its open mail. A press opens its page.

  ## Test ids

  `team-card` (with `data-team`, `data-state`), `teams-loading`, `teams-error`, `teams-empty`, `teams-more`; in a card
  the `data-role`s `name`, `project`, `lead`, `tile`, `bots`, `day`, `budget`.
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

  # As many bots as a card draws; the number beside them counts all.
  @tiles 6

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
    assigns = Parts.rows_shown(assigns)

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
      |> assign(:tiles, Enum.take(team.tiles, @tiles))
      |> assign(:new?, TableTemplate.just_arrived?(team))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(team, assigns.state))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.team_path(@record.id)}
      class={[
        "mk-card flex min-w-0 flex-col gap-2.5 rounded-2xl border bg-white p-4 text-inherit no-underline",
        (@stands == :held && "border-[#ecd9a8]") || "border-[#ecebe6]",
        @new? && "mk-new"
      ]}
      data-testid="team-card"
      data-team={@record.id}
      data-state={@stands}
    >
      <span class="flex items-start justify-between gap-2">
        <span
          class={["min-w-0 text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          data-role="name"
        >
          {@record.name}
        </span>
        <Components.chip class="max-w-[50%]">
          <span class="truncate" data-role="project">{Words.project(@record)}</span>
        </Components.chip>
      </span>
      <Components.site_label :if={@site} name={@site} />
      <span class="line-clamp-2 min-h-[34px] text-[11.5px] font-medium leading-[1.5] text-[#5c5a54]">
        {@record.job}
      </span>
      <span class="flex flex-wrap items-center gap-2">
        <Parts.bot_tile
          :for={bot <- @tiles}
          name={bot.name}
          state={bot.state}
          lead?={bot.id == @record.lead_id}
        />
        <span class="text-[11px] font-medium text-[#6f6d68]" data-role="bots">
          {Words.bots(@numbers.bots)}
        </span>
        <span :if={@stands != :on_duty} class="ms-auto">
          <Components.pill entry={Words.team(@stands)} />
        </span>
      </span>
      <span class="text-[11.5px] font-medium text-[#6f6d68]" data-role="lead">
        {(@record.lead && gettext("led by {$name}", name: @record.lead.name)) ||
          gettext("no lead yet")}
      </span>
      <span class="grid grid-cols-3 gap-2" data-role="day">
        <.number value={@numbers.mail} label={gettext("in the mailbox")} />
        <.number value={@numbers.woke_today} label={gettext("wakes today")} />
        <.number value={@numbers.asked_today} label={gettext("asked a person")} />
      </span>
      <span class="mt-auto flex items-end gap-2.5">
        <Components.level_pill level={@record.level} />
        <span class="min-w-0 flex-auto">
          <Parts.budget_bar budget={List.first(@numbers.budgets)} brief?={true} />
        </span>
      </span>
    </.link>
    """
  end

  attr(:value, :integer, required: true)
  attr(:label, :string, required: true)

  defp number(assigns) do
    ~H"""
    <span class="min-w-0">
      <span class={["block text-[17px] font-semibold text-[#17161a]", Components.space_font()]}>
        {@value}
      </span>
      <span class="block text-[11px] font-medium leading-[1.3] text-[#6f6d68]">{@label}</span>
    </span>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="teams-loading" />
    """
  end
end
