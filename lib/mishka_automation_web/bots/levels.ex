# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Levels do
  @moduledoc """
  The level of a bot (#59) and of a team (#58) on their pages: the card with the four levels, "Lower it" of a team,
  "Ask to go up" of either, and what moved it.

  The page calls `attach/2` in `mount/3`, draws `card/1` and `moves/1` in a tab with what `facts/3` read for it, and
  `window/1` last in its markup. `attach/2` answers the buttons itself, and a form that was saved runs the page's `reload`.

  ## Test ids

  `level-card`, `level-step` (with `data-level` and `data-current`), `level-bot` (with `data-bot`), `level-lower`,
  `level-ask`, `level-asked`, `level-why-not`, `level-move`, `level-window`, `level-window-save`, `level-evidence`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.{Bot, BotTeam}
  alias MishkaAutomation.Bots.Levels
  alias MishkaAutomation.Bots.Page.{LevelAskForm, LevelLowerForm}
  alias MishkaAutomationWeb.Bots.Parts
  alias MishkaAutomationWeb.{Components, Design, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Workflow.Parts, as: WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket

  @window "level-window"
  @resources [LevelAskForm, LevelLowerForm]

  @doc "What `card/1` and `moves/1` draw of `record`, a bot or a team with the bots `members`."
  @spec facts(Bot.t() | BotTeam.t(), [Bot.t()], map()) :: %{
          standing: Levels.standing(),
          moves: [MishkaAutomation.LevelChange.t()]
        }
  def facts(record, members, person),
    do: %{standing: Levels.standing(record), moves: Levels.ledger(members, person)}

  @doc "Puts the buttons of the level on the page; `reload` reads the page's facts again after a change."
  @spec attach(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, reload) do
    socket
    |> assign(level_act: nil)
    |> attach_hook(:bot_levels, :handle_event, &pressed/3)
    |> attach_hook(:bot_levels_saved, :handle_info, &saved(&1, &2, reload))
  end

  defp pressed("level_lower", _params, %{assigns: %{may_write?: true} = assigns} = socket) do
    case assigns[:team] do
      %BotTeam{archived_at: nil, level: level} = team when level > 1 ->
        {:halt, opened(socket, %{form: LevelLowerForm, record: team, defaults: lowering(team)})}

      _not_a_team ->
        {:halt, socket}
    end
  end

  defp pressed("level_ask", _params, %{assigns: %{may_write?: true} = assigns} = socket) do
    record = assigns[:team] || assigns[:bot]

    case Levels.standing(record) do
      %{may_ask: :ok} = standing ->
        {:halt,
         opened(socket, %{form: LevelAskForm, record: record, defaults: asking(record, standing)})}

      %{may_ask: {:error, sentence}} ->
        {:halt, Toast.push(socket, :error, sentence)}
    end
  end

  defp pressed("level_" <> _another, _params, socket), do: {:halt, socket}
  defp pressed(_event, _params, socket), do: {:cont, socket}

  defp lowering(%{id: id, level: level}),
    do: %{
      record_id: id,
      level: to_string(level - 1),
      levels: for(n <- 1..(level - 1), do: {gettext("Level {$n}", n: n), to_string(n)})
    }

  defp asking(record, %{workflow: workflow, numbers: numbers}) do
    workflow
    |> WorkflowParts.ask_defaults()
    |> Map.take([:to_id, :people])
    |> Map.merge(%{record_id: record.id, about: about(record), numbers: numbers})
  end

  defp about(%BotTeam{}), do: "team"
  defp about(%Bot{}), do: "bot"

  defp opened(socket, act) do
    socket
    |> assign(:level_act, Map.put(act, :round, System.unique_integer([:positive])))
    |> Windows.open(@window)
  end

  defp saved(message, socket, reload) do
    Parts.form_done(message, socket,
      window: @window,
      act: :level_act,
      of: @resources,
      done: &done/1,
      reload: reload
    )
  end

  defp done(LevelAskForm), do: gettext("The request was sent. It waits in Decisions.")
  defp done(LevelLowerForm), do: gettext("The team is at a lower level now, and every bot of it.")

  ## Drawing

  attr(:record, :map, required: true)
  attr(:standing, :map, required: true)
  attr(:members, :list, default: [])
  attr(:user, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  @doc "The level of a bot or of a team, the four there are, and how it moves."
  def card(assigns) do
    assigns =
      assigns
      |> assign(:team?, is_struct(assigns.record, BotTeam))
      |> assign(:decisions?, SidebarMenu.opens?(assigns.user, "automation.decisions"))

    ~H"""
    <Components.card
      title={gettext("Level {$n}: {$rule}", n: @record.level, rule: Design.level(@record.level).rule)}
      icon="shield"
      sub={
        (@team? && gettext("One level for the team. A bot of it can be lower, never higher.")) ||
          gettext("How much it does before it asks a person.")
      }
      testid="level-card"
    >
      <p class="m-0 text-xs font-medium leading-[1.55] text-[#6f6d68]">{means(@record.level)}</p>
      <ol class="m-0 mt-3.5 grid list-none grid-cols-2 gap-1.5 p-0">
        <li
          :for={level <- Design.levels()}
          class={[
            "rounded-xl border px-[11px] py-[9px]",
            (level == @record.level && "border-[#5b57d6] bg-[#faf9ff]") || "border-[#ecebe6] bg-white"
          ]}
          aria-current={level == @record.level && "true"}
          data-testid="level-step"
          data-level={level}
          data-current={to_string(level == @record.level)}
        >
          <span class={[
            "block text-xs font-bold",
            (level == @record.level && "text-[#4f4bcc]") || "text-[#17161a]"
          ]}>
            {Design.level(level).label}
          </span>
          <span class="mt-0.5 block text-[11px] font-medium leading-[1.4] text-[#6f6d68]">
            {Design.level(level).rule}
          </span>
        </li>
      </ol>
      <div :if={@members != []} class="mt-3.5 flex flex-col">
        <div
          :for={bot <- @members}
          class="flex items-center justify-between gap-2.5 border-t border-[#f0efea] py-[9px]"
          data-testid="level-bot"
          data-bot={bot.name}
        >
          <.link
            navigate={Routes.bot_path(bot.id, "settings")}
            class="min-w-0 truncate text-[12.5px] font-bold text-[#17161a] no-underline"
          >
            {bot.name}
          </.link>
          <Components.level_pill level={bot.level} />
        </div>
      </div>
      <div :if={@may_write? and is_nil(@record.archived_at)} class="mt-3.5">
        <div class="flex flex-wrap items-center gap-2">
          <Components.action_button
            :if={@team? and @record.level > 1}
            phx-click="level_lower"
            data-testid="level-lower"
          >
            {gettext("Lower it")}
          </Components.action_button>
          <Components.action_button
            :if={@standing.may_ask == :ok}
            phx-click="level_ask"
            data-testid="level-ask"
          >
            {gettext("Ask to go up")}
          </Components.action_button>
          <Components.action_button
            :if={@standing.asked? and @decisions?}
            navigate={Routes.decisions_path()}
            data-testid="level-asked"
          >
            {gettext("Open the request")}
          </Components.action_button>
        </div>
        <p
          :if={@standing.may_ask != :ok}
          class="mt-2.5 mb-0 text-xs font-medium leading-[1.55] text-[#6f6d68]"
          data-testid="level-why-not"
        >
          {elem(@standing.may_ask, 1)}
        </p>
      </div>
    </Components.card>
    """
  end

  defp means(1), do: gettext("A person lets each wake go first, on a card in Decisions.")

  defp means(2),
    do: gettext("It reads and answers alone. A tool that changes something asks a person first.")

  defp means(_earned),
    do:
      gettext(
        "A tool that may run alone does. One that asks first still asks, and so does everything a chat asked for."
      )

  attr(:moves, :list, required: true)

  @doc "What moved the level of these bots, the newest first."
  def moves(assigns) do
    ~H"""
    <div
      :for={move <- @moves}
      class="border-t border-[#f0efea] py-2.5 text-xs font-medium text-[#5c5a54]"
      data-testid="level-move"
    >
      <span class="font-bold text-[#17161a]">{moved(move)}</span>
      <span class="block">{who(move)}<span :if={note(move)}>: {note(move)}</span></span>
      <span class="block text-[11px] text-[#6f6d68]"><Parts.moment at={move.inserted_at} /></span>
    </div>
    """
  end

  defp moved(%{kind: :raised} = move),
    do: gettext("{$name} went up to level {$n}", name: move.workflow_name, n: move.level)

  defp moved(%{kind: :dropped} = move),
    do: gettext("{$name} went down to level {$n}", name: move.workflow_name, n: move.level)

  defp moved(%{kind: :undone} = move),
    do: gettext("The raise of {$name} was taken back", name: move.workflow_name)

  defp moved(%{kind: :refused} = move),
    do: gettext("{$name} was not raised to level {$n}", name: move.workflow_name, n: move.level)

  defp moved(%{kind: :closed} = move),
    do: gettext("The request of {$name} was closed", name: move.workflow_name)

  defp moved(%{kind: :expired} = move),
    do: gettext("Nobody answered the request of {$name}", name: move.workflow_name)

  defp who(%{by_id: nil}), do: gettext("By itself")
  defp who(%{by_text: text}), do: gettext("By {$name}", name: text || gettext("somebody"))

  defp note(%{anyway: anyway}) when is_binary(anyway), do: anyway
  defp note(%{reason: reason}), do: reason

  attr(:act, :any, required: true)
  attr(:user, :map, required: true)

  @doc "The window that lowers a level or asks for the next one, when it is open."
  def window(%{act: nil} = assigns), do: ~H""

  def window(%{act: %{form: LevelLowerForm}} = assigns) do
    ~H"""
    <Parts.form_window
      id="level-window"
      icon="shield"
      title={gettext("Lower the level of {$name}", name: @act.record.name)}
      sub={
        gettext("It takes effect at once, for every bot of the team. Going up again needs evidence.")
      }
      resource={LevelLowerForm}
      round={@act.round}
      user={@user}
      defaults={@act.defaults}
      save={gettext("Lower the level")}
      testid="level-window-save"
    />
    """
  end

  def window(assigns) do
    ~H"""
    <Parts.form_window
      id="level-window"
      icon="shield"
      title={
        gettext("Ask to raise {$name} to level {$n}",
          name: @act.record.name,
          n: @act.record.level + 1
        )
      }
      sub={gettext("A person who may raise levels decides. The evidence goes with the request.")}
      resource={LevelAskForm}
      round={@act.round}
      user={@user}
      defaults={Map.delete(@act.defaults, :numbers)}
      save={gettext("Send the request")}
      testid="level-window-save"
    >
      <:lead>
        <p
          class="m-0 mb-3.5 rounded-xl border border-[#cfe9dc] bg-[#f3f8f4] px-3 py-2.5 text-[12.5px] font-semibold leading-[1.55] text-[#177a53]"
          data-testid="level-evidence"
        >
          {gettext(
            "Evidence: {$runs} wakes at this level, the last {$clean} in a row ended well, and {$failed} failed this week.",
            runs: @act.defaults.numbers.runs,
            clean: @act.defaults.numbers.clean,
            failed: @act.defaults.numbers.failed_week
          )}
        </p>
      </:lead>
    </Parts.form_window>
    """
  end
end
