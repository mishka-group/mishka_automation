# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Parts do
  @moduledoc """
  What the Bots page and one bot's page draw (#38, #59, design boards Bots and Bot).

  ## Test ids

  `bots-tiles`, `bots-tile-<teams|bots|mail|asked>`, `bots-search`, `bots-state`, `bot-window`,
  `bot-save`, `bot-talk-window`, `bot-talk-send`, `bots-teams`, `bots-held`, `team-spent`, `team-spent-raise`, `team-hold` (with `data-hold`),
  `team-hold-lift`, `team-window`, `team-save`, `start-from`, `start-from-card` (with `data-key`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotItem, BotTeam}
  alias MishkaAutomation.Bots.Page.TeamForm
  alias MishkaAutomation.Bots.{Templates, Tools}
  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomationWeb.Bots.Words
  alias MishkaAutomationWeb.{Components, Design, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Table.Templates.Shared
  alias MishkaGervaz.Toast

  @doc "The page with the window that is open closed (its assign `window` names one of `windows`), if one is."
  @spec closed(Phoenix.LiveView.Socket.t(), %{atom() => String.t()}) ::
          Phoenix.LiveView.Socket.t()
  def closed(%{assigns: %{window: nil}} = socket, _windows), do: socket

  def closed(%{assigns: %{window: which}} = socket, windows),
    do: socket |> Windows.close(windows[which]) |> assign(:window, nil)

  @doc "The assigns of a table's template with where its rows stand: `:shown`, `:more?`, `:loading?` at first, and `:failed?`."
  @spec rows_shown(map()) :: map()
  def rows_shown(%{state: state} = assigns) do
    counts = Shared.table_counts(state)

    assign(assigns,
      shown: counts.shown,
      more?: counts.more?,
      loading?: state.loading in [:initial, :loading] and state.loading_type != :more,
      failed?: state.loading == :error and counts.shown == 0
    )
  end

  attr(:name, :string, required: true)
  attr(:state, :atom, required: true)
  attr(:lead?, :boolean, default: false)

  @doc "The tile of a bot: its initials, with a dot that says what it does now, violet for a lead."
  @spec bot_tile(map()) :: Phoenix.LiveView.Rendered.t()
  def bot_tile(assigns) do
    ~H"""
    <span
      class="relative inline-flex flex-none"
      title={gettext("{$name}: {$state}", name: @name, state: Words.state(@state).label)}
      data-role="tile"
      data-state={@state}
    >
      <Components.avatar
        name={@name}
        class={[
          "h-[30px]! w-[30px]! rounded-[9px]!",
          (@lead? && "bg-[#eeedfb] text-[#4f4bcc]") || "bg-[#eef1fb] text-[#3d55b8]"
        ]}
      />
      <span
        class={[
          "absolute -end-[3px] -bottom-[3px] h-[9px] w-[9px] rounded-full border-2 border-white",
          dot(@state)
        ]}
        aria-hidden="true"
      ></span>
    </span>
    """
  end

  defp dot(:awake), do: "bg-[#2f9e6e] mk-pulse-g"
  defp dot(state) when state in [:held, :paused], do: "bg-[#d99a2b]"
  defp dot(_asleep), do: "bg-[#c9c6c0]"

  attr(:text, :string, required: true)
  attr(:class, :any, default: nil)

  @doc "What somebody wrote, with its own line breaks and none of the page's."
  def said(assigns) do
    ~H"""
    <p class={["whitespace-pre-line [overflow-wrap:anywhere]", @class]} phx-no-format>{@text}</p>
    """
  end

  attr(:dirty?, :boolean, required: true)
  attr(:testid, :string, required: true)

  @doc "\"Changes not saved\", while the form of a settings tab holds some."
  @spec unsaved(map()) :: Phoenix.LiveView.Rendered.t()
  def unsaved(assigns) do
    ~H"""
    <span
      :if={@dirty?}
      class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
      role="status"
      data-testid={@testid}
    >
      {gettext("Changes not saved")}
    </span>
    """
  end

  @doc """
  What a page does as a form in one of its windows is saved or left: the window `:window` closes, the assign `:act`
  that says which form is open is emptied, and after a save the page reads its facts again and says `:done` of the
  form's resource. `:of` are the resources of the window; any other message goes on.
  """
  @spec form_done(term(), Phoenix.LiveView.Socket.t(), keyword()) ::
          {:cont | :halt, Phoenix.LiveView.Socket.t()}
  def form_done({:form_saved, :create, %resource{}}, socket, opts) do
    case resource in opts[:of] do
      true ->
        text = opts[:done].(resource)
        {:halt, socket |> form_left(opts) |> opts[:reload].() |> Toast.push(:ok, text)}

      false ->
        {:cont, socket}
    end
  end

  def form_done({:form_cancelled, resource}, socket, opts) do
    case resource in opts[:of] do
      true -> {:halt, form_left(socket, opts)}
      false -> {:cont, socket}
    end
  end

  def form_done(_message, socket, _opts), do: {:cont, socket}

  defp form_left(socket, opts),
    do: socket |> Windows.close(opts[:window]) |> assign(opts[:act], nil)

  @doc "The numbers over the list."
  attr(:numbers, :map, default: nil)

  def tiles(assigns) do
    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="bots-tiles">
      <Components.stat_tile
        label={gettext("Teams")}
        value={(@numbers && @numbers.teams) || "-"}
        note={held_note(@numbers)}
        tone={:info}
        testid="bots-tile-teams"
      />
      <Components.stat_tile
        label={gettext("Bots")}
        value={(@numbers && @numbers.bots) || "-"}
        note={bots_note(@numbers)}
        tone={:ok}
        testid="bots-tile-bots"
      />
      <Components.stat_tile
        label={gettext("In the mailboxes")}
        value={(@numbers && @numbers.mail) || "-"}
        note={gettext("items no bot finished yet")}
        tone={:blue}
        testid="bots-tile-mail"
      />
      <Components.stat_tile
        label={gettext("Asked a person today")}
        value={(@numbers && @numbers.asked) || "-"}
        note={gettext("before they went on")}
        tone={:warn}
        testid="bots-tile-asked"
      />
    </div>
    """
  end

  # The list under the tile has them too, last, so the number says that it leaves them out.
  defp bots_note(%{archived: archived, awake: awake}) when archived > 0,
    do: gettext("{$awake} awake now · {$archived} archived", awake: awake, archived: archived)

  defp bots_note(numbers),
    do: gettext("{$count} awake now", count: (numbers && numbers.awake) || "-")

  defp held_note(%{held: count}) when count > 0,
    do: gettext("{$count} on hold", count: count)

  defp held_note(_none), do: gettext("none on hold")

  attr(:rooms, :list, required: true)

  @doc "The rooms of a chat where people reach a team or a bot, each a link to its channel. Nothing for none."
  def reached(assigns) do
    ~H"""
    <div :if={@rooms != []} class="mt-2 flex flex-wrap gap-1.5" data-testid="bot-rooms">
      <.link
        :for={room <- @rooms}
        navigate={Routes.channel_path(room.account.platform)}
        class="min-w-0 max-w-full no-underline"
      >
        <Components.chip class="max-w-full" title={Rooms.label(room, room.account)}>
          <Components.glyph name="hash" size={11} class="flex-none" />
          <span class="min-w-0 truncate">{Rooms.label(room, room.account)}</span>
        </Components.chip>
      </.link>
    </div>
    """
  end

  attr(:user, :map, required: true)
  attr(:holds, :list, required: true)
  attr(:spent, :list, required: true, doc: "`MishkaAutomation.Bots.Page.spent_teams/1`")
  attr(:may_write?, :boolean, required: true)

  @doc """
  The section "Teams": a card for each (`MishkaAutomationWeb.Templates.BotTeamRows`), then what holds one: its spent
  budget, or a person with why.
  """
  def teams(assigns) do
    assigns =
      assign(assigns,
        resource: BotTeam,
        trust?: SidebarMenu.opens?(assigns.user, "automation.trust")
      )

    ~H"""
    <section class="flex flex-col gap-4" aria-label={gettext("Teams")} data-testid="bots-teams">
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="bot-teams-table"
        resource={@resource}
        current_user={@user}
      />
      <div
        :if={@holds != [] or @spent != []}
        class="mk-in rounded-2xl border border-[#f0e1b8] bg-[#fdf9ee] px-5 py-4"
        data-testid="bots-held"
      >
        <div class="mb-1 flex items-start gap-3">
          <span
            class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#fbe9d3] text-[#9a5b12]"
            aria-hidden="true"
          >
            <Components.glyph name="pause" size={16} />
          </span>
          <div class="min-w-0">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Held teams")}
            </h2>
            <p class="mt-0.5 mb-0 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "A held team starts nothing. Its mail keeps arriving and waits. It works again only when every hold is lifted."
              )}
            </p>
          </div>
        </div>
        <.spent
          :for={{team, budget} <- @spent}
          team={team}
          budget={budget}
          trust?={@trust?}
          testid="team-spent"
        />
        <.hold
          :for={hold <- @holds}
          hold={hold}
          team={hold.team}
          user={@user}
          may_write?={@may_write?}
        />
      </div>
    </section>
    """
  end

  attr(:team, :any, default: nil)
  attr(:budget, :map, required: true)
  attr(:trust?, :boolean, required: true)
  attr(:testid, :string, required: true)

  @doc "A team held by its spent budget: what it spent, and the button that raises it."
  def spent(assigns) do
    ~H"""
    <div class={held_row()} data-testid={@testid} data-team={@team && @team.id}>
      <.link
        :if={@team}
        navigate={Routes.team_path(@team.id)}
        class="text-[12.5px] font-bold text-[#17161a] no-underline"
      >
        {@team.name}
      </.link>
      <.site_of team={@team} />
      <Components.pill entry={Map.put(Design.tone(:warn), :label, gettext("Budget reached"))} />
      <span class="min-w-0 flex-auto">
        {gettext("{$spent} of {$cap} this month. It goes on with more, or next month.",
          spent: Words.cost(@budget.spent),
          cap: Words.cost(@budget.cap)
        )}
      </span>
      <Components.action_button
        :if={@trust?}
        navigate={Routes.trust_path(budget: @budget.id)}
        data-testid={@testid <> "-raise"}
      >
        {gettext("Raise the budget")}
      </Components.action_button>
    </div>
    """
  end

  attr(:team, :any, required: true)

  defp site_of(assigns) do
    ~H"""
    <Components.site_label :if={match?(%{site: %{name: _name}}, @team)} name={@team.site.name} />
    """
  end

  defp held_row,
    do:
      "mt-2 flex flex-wrap items-center gap-x-3 gap-y-1.5 rounded-xl border border-[#f0e1b8] bg-white px-3 py-2.5 text-xs font-medium text-[#5c5a54]"

  attr(:hold, :map, required: true)
  attr(:team, :any, default: nil)
  attr(:user, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  @doc "One hold of a person on a team: whose, why, since when, and its one button."
  def hold(assigns) do
    ~H"""
    <div class={held_row()} data-testid="team-hold" data-hold={@hold.id}>
      <.link
        :if={@team}
        navigate={Routes.team_path(@team.id)}
        class="text-[12.5px] font-bold text-[#17161a] no-underline"
      >
        {@team.name}
      </.link>
      <.site_of team={@team} />
      <Components.pill entry={
        Map.put(
          Design.tone(:warn),
          :label,
          gettext("Held by {$name}", name: holder(@hold, @user))
        )
      } />
      <span class="min-w-0 flex-auto [overflow-wrap:anywhere]">
        {@hold.note || gettext("No reason was given.")}
      </span>
      <.moment at={@hold.inserted_at} />
      <Components.action_button
        :if={@may_write?}
        phx-click="ask_lift"
        phx-value-id={@hold.id}
        data-testid="team-hold-lift"
      >
        {(@hold.by_id == @user.id && gettext("Lift your hold")) || gettext("Lift this hold")}
      </Components.action_button>
    </div>
    """
  end

  defp holder(%{by_id: id}, %{id: id}), do: gettext("you")
  defp holder(%{by_name: name}, _user) when is_binary(name), do: name
  defp holder(_hold, _user), do: gettext("a person who is gone")

  @doc """
  The section "All bots": its search, its states and the table (`MishkaAutomationWeb.Templates.BotRows`).
  """
  attr(:user, :map, required: true)
  attr(:q, :string, default: nil)
  attr(:state, :string, required: true)
  attr(:url_state, :map, default: nil)
  attr(:numbers, :map, default: nil, doc: "how many bots each state has; nil while it is read")

  def table(assigns) do
    assigns = assign(assigns, bot: Bot, search: MishkaAutomation.Bots.Search)

    ~H"""
    <Components.card class="overflow-hidden" body_class="p-0">
      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-[18px] pb-3">
        <div>
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("All bots")}
          </h2>
          <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
            {(@user.site_id &&
                gettext(
                  "Every bot of this site with its state and what it holds. Press one to open it."
                )) ||
              gettext(
                "Every bot of every site with its state and what it holds. Press one to open it."
              )}
          </p>
        </div>
        <div class="flex flex-wrap items-center gap-2 max-[640px]:w-full">
          <div
            class={[
              "relative w-[230px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
              "[&_input]:h-[34px] [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
              "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
            ]}
            data-testid="bots-search"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="bots-search-form"
              resource={@search}
              current_user={@user}
              submit={:external}
              defaults={%{q: @q}}
            />
            <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68]">
              <Components.glyph name="search" size={14} />
            </span>
          </div>
          <Components.segmented
            options={[
              %{value: "all", label: gettext("All"), count: of_all(@numbers)},
              %{value: "awake", label: gettext("Awake"), count: of_state(@numbers, :awake)},
              %{value: "asleep", label: gettext("Asleep"), count: of_state(@numbers, :asleep)},
              %{
                value: "held",
                label: gettext("Held or archived"),
                count: of_state(@numbers, :stopped)
              }
            ]}
            value={@state}
            event="state"
            param="state"
            label={gettext("Which bots")}
            testid="bots-state"
          />
        </div>
      </div>
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="bots-table"
        resource={@bot}
        current_user={@user}
        url_state={@url_state}
      />
      <p class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("A bot acts under its own account, and its owner answers for it.")}
      </p>
    </Components.card>
    """
  end

  defp of_all(nil), do: :loading
  defp of_all(numbers), do: numbers.bots + numbers.archived

  defp of_state(nil, _state), do: :loading
  defp of_state(numbers, state), do: Map.fetch!(numbers, state)

  attr(:budget, :any, required: true)
  attr(:brief?, :boolean, default: false, doc: "without \"this month\", for a card")
  attr(:bare?, :boolean, default: false, doc: "the bar alone, where its sum stands beside it")

  @doc "What a team spent of its month's budget, as a bar with its line of warning; nothing for no budget."
  def budget_bar(%{budget: nil} = assigns) do
    ~H"""
    <span class="text-[11.5px] font-medium text-[#6f6d68]" data-role="budget">
      {gettext("No budget of its own")}
    </span>
    """
  end

  def budget_bar(assigns) do
    assigns = assign(assigns, share: share(assigns.budget), tone: bar_tone(assigns.budget.state))

    ~H"""
    <span class="block" data-role="budget" data-state={@budget.state}>
      <span
        :if={!@bare?}
        class="flex justify-between gap-2 text-[11.5px] font-semibold text-[#3a382f]"
      >
        <span title={gettext("this month")}>
          {gettext("{$spent} of {$cap}",
            spent: Words.cost(@budget.spent),
            cap: Words.cost(@budget.cap)
          )}
        </span>
        <span :if={!@brief?} class="text-[#6f6d68]">{gettext("this month")}</span>
      </span>
      <span class="mt-1 block h-1.5 overflow-hidden rounded-full bg-[#f0efea]" aria-hidden="true">
        <span class={["block h-full rounded-full", @tone]} style={"width: #{@share}%"}></span>
      </span>
    </span>
    """
  end

  defp share(%{spent: spent, cap: cap}) do
    spent
    |> Decimal.div(Decimal.max(cap, Decimal.new("0.01")))
    |> Decimal.mult(100)
    |> Decimal.min(100)
    |> Decimal.round()
    |> Decimal.to_integer()
  end

  defp bar_tone(:held), do: "bg-[#c8546d]"
  defp bar_tone(:near_limit), do: "bg-[#d99a1c]"
  defp bar_tone(_on_track), do: "bg-[#6d69e6]"

  attr(:id, :string, required: true)
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:sub, :string, required: true)
  attr(:resource, :atom, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:record_id, :string, default: nil)
  attr(:defaults, :map, default: %{})
  attr(:save, :string, required: true)
  attr(:tone, :atom, default: :info)
  attr(:note, :string, default: nil)
  attr(:class, :string, default: "sm:w-[min(620px,calc(100vw-48px))]")
  attr(:testid, :string, required: true)
  slot(:lead, doc: "what stands over the form")

  @doc "A window that holds one gervaz form, with Cancel and its own button."
  def form_window(assigns) do
    assigns = assign(assigns, :form_id, "#{assigns.id}-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id={@id}
      icon={@icon}
      tone={@tone}
      title={@title}
      sub={@sub}
      request_close={Windows.ask_close(@id)}
      class={@class}
    >
      {render_slot(@lead)}
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        record_id={@record_id}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">{@note}</span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={if @tone == :danger, do: :danger, else: :primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid={@testid}
        >
          {@save}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:team, :any, default: nil)
  attr(:start, :string, default: nil, doc: "the key of the template it starts from")

  @doc "The window that makes a team, or changes `team`."
  def team_window(assigns) do
    template = Templates.named(:team, assigns.start, assigns.user.site_id)

    assigns =
      assigns
      |> assign(:resource, if(assigns.team, do: BotTeam, else: TeamForm))
      |> assign(:filled, filled(template, assigns.user))

    ~H"""
    <.form_window
      id="team-window"
      icon="users"
      title={(@team && gettext("Edit {$name}", name: @team.name)) || gettext("New team")}
      sub={
        (@team && gettext("Its name, its job and who answers for it.")) ||
          gettext("One job, one mailbox, one budget and a bot that leads.")
      }
      resource={@resource}
      round={@round}
      user={@user}
      record_id={@team && @team.id}
      defaults={Map.put(@filled, :site_id, (@team && @team.site_id) || @user.site_id)}
      save={(@team && gettext("Save the team")) || gettext("Create the team")}
      note={if(is_nil(@team), do: gettext("All of it is made, or nothing."))}
      class="sm:w-[min(780px,calc(100vw-48px))]"
      testid="team-save"
    >
      <:lead>
        <.start_from
          :if={is_nil(@team)}
          kind={:team}
          start={@start}
          site_id={@user.site_id}
          none={{gettext("An empty team"), gettext("You add the lead and the members yourself.")}}
        />
      </:lead>
    </.form_window>
    """
  end

  # What a form starts with from a template: a team's says its lead and its members by their templates.
  defp filled(nil, _user), do: %{}

  defp filled(%{kind: :team} = template, user) do
    lead = Templates.named(:bot, template.lead, user.site_id)

    template
    |> Map.take([:name, :job, :members])
    |> Map.merge(%{from: template.key, lead_name: lead && lead.name})
  end

  defp filled(template, user), do: Templates.facts(template, user, user.site_id)

  attr(:kind, :atom, required: true)
  attr(:start, :string, required: true)
  attr(:site_id, :string, required: true)
  attr(:none, :any, required: true, doc: "the words of an empty one: its label and its summary")

  # One press fills the form again (`start_from` of the page), so the cards stand over it.
  defp start_from(assigns) do
    {label, summary} = assigns.none

    assigns =
      assign(assigns, :cards, [
        %{key: "", label: label, summary: summary} | Templates.all(assigns.kind, assigns.site_id)
      ])

    ~H"""
    <div class="mb-4" data-testid="start-from">
      <div class="mb-2 text-xs font-semibold text-[#5c5a54]" id={"start-from-#{@kind}"}>
        {gettext("Start from")}
      </div>
      <div
        class="grid max-h-[212px] grid-cols-3 gap-2 overflow-y-auto max-[640px]:grid-cols-1"
        role="group"
        aria-labelledby={"start-from-#{@kind}"}
      >
        <button
          :for={card <- @cards}
          type="button"
          phx-click="start_from"
          phx-value-key={card.key}
          aria-pressed={to_string(card.key == (@start || ""))}
          class={[
            "flex min-w-0 cursor-pointer flex-col gap-1 rounded-xl border bg-white px-3 py-2.5 text-start",
            (card.key == (@start || "") && "border-[#6d69e6] bg-[#faf9ff]") || "border-[#ecebe6]"
          ]}
          data-testid="start-from-card"
          data-key={card.key}
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{card.label}</span>
          <span class="text-[11.5px] font-medium leading-[1.45] text-[#6f6d68]">{card.summary}</span>
        </button>
      </div>
    </div>
    """
  end

  @doc "The window that makes a bot, or changes `bot`."
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:bot, :any, default: nil)
  attr(:defaults, :map, default: %{})
  attr(:start, :string, default: nil, doc: "the key of the template it starts from")

  def bot_window(assigns) do
    template = Templates.named(:bot, assigns.start, assigns.user.site_id)

    assigns =
      assigns
      |> update(:defaults, &Map.merge(&1, filled(template, assigns.user)))
      |> assign(:form_id, "bot-form-#{assigns.round}")
      |> assign(:resource, Bot)

    ~H"""
    <UIAdapter.window
      id="bot-window"
      icon="bot"
      title={(@bot && gettext("Edit {$name}", name: @bot.name)) || gettext("New bot")}
      sub={
        (@bot && gettext("A change takes effect on its next wake.")) ||
          gettext("One narrow job, its own limits, and a person who answers for it.")
      }
      request_close={Windows.ask_close("bot-window")}
      class="sm:w-[min(780px,calc(100vw-48px))]"
    >
      <.start_from
        :if={is_nil(@bot)}
        kind={:bot}
        start={@start}
        site_id={@user.site_id}
        none={{gettext("An empty bot"), gettext("You say what it does yourself.")}}
      />
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        record_id={@bot && @bot.id}
        submit={:external}
        defaults={Map.put(@defaults, :offer, {Tools, :pickable, []})}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {if(is_nil(@bot), do: gettext("It is asleep until something reaches it."))}
        </span>
        <Components.action_button phx-click={Windows.ask_close("bot-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="bot-save"
        >
          {(@bot && gettext("Save the bot")) || gettext("Create the bot")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc ~s(The window "Talk to <the bot>".)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:bot, :map, required: true)

  def talk_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "bot-item-form-#{assigns.round}")
      |> assign(:resource, BotItem)

    ~H"""
    <UIAdapter.window
      id="bot-talk-window"
      icon="chat"
      title={gettext("Talk to {$name}", name: @bot.name)}
      sub={gettext("You see the answer in its mailbox and in your notifications.")}
      request_close={Windows.ask_close("bot-talk-window")}
      class="sm:w-[min(620px,calc(100vw-48px))]"
    >
      <Components.banner :if={@bot.paused_at} tone={:warn} icon="pause" testid="bot-talk-paused">
        {gettext("It is paused. Your message waits in its mailbox until it is on again.")}
      </Components.banner>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={%{bot_id: @bot.id, site_id: @bot.site_id}}
        notify_dirty
      />
      <p class="mt-3 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "Who can read it: you, and whoever may read this site's Knowledge here. Its text is sent to the bot's model."
        )}
      </p>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("bot-talk-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="bot-talk-send"
        >
          {gettext("Send it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc "A moment as how long ago it was, with the whole time as its title."
  attr(:at, :any, required: true)

  def moment(assigns) do
    ~H"""
    <time :if={@at} datetime={DateTime.to_iso8601(@at)} title={Localized.datetime(@at)}>
      {WorkflowParts.ago(@at)}
    </time>
    """
  end
end
