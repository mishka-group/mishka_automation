# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.Log do
  @moduledoc """
  "Messages, as they pass" on the page of a chat platform (#60, design board Channel): a dark list of
  what was heard, what was sent and what a person looks at first (`MishkaAutomation.Channels.Passed`), the
  newest on top, and the drawer of one line. What waits for a person says for whom, and its drawer opens the
  card for who may see the decisions.

  A line says when, which way, where, what it was and how it ended. What was written is not shown: it
  is kept with the message and goes with it.

  ## Test ids

  `channel-log`, `channel-log-live`, `channel-log-view-<all|waits|refused>`, `channel-log-line` (with
  `data-line`, `data-tone`), `channel-log-none`, `channel-log-more`, `channel-line-drawer`,
  `channel-line-again`, `channel-line-card`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{BotItem, ChannelDelivery, ChannelEvent, Wait}
  alias MishkaAutomation.Channels.{Held, Passed}
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @drawer "channel-line-drawer"

  @fg %{
    ok: "text-[#4fd39f]",
    warn: "text-[#f0b453]",
    bad: "text-[#f08aa0]",
    mute: "text-[#8a877f]"
  }

  @doc "The id of the drawer of one line."
  @spec drawer_id() :: String.t()
  def drawer_id, do: @drawer

  attr(:lines, :any, required: true, doc: "the page's stream of lines")
  attr(:count, :any, required: true, doc: "how many lines it holds, nil while they are read")
  attr(:view, :string, required: true)
  attr(:more?, :boolean, required: true)

  attr(:standing, :atom,
    required: true,
    doc: "`MishkaAutomationWeb.Channels.Parts.standing/1` of the page's accounts"
  )

  @doc "The log."
  def log(assigns) do
    ~H"""
    <Components.dark_block
      tag="section"
      class="min-w-0 rounded-2xl px-5 py-[18px]"
      data-testid="channel-log"
    >
      <div class="flex flex-wrap items-center gap-2.5">
        <h2 class="m-0 inline-flex items-center gap-2 text-[13px] font-bold text-white">
          <Components.glyph name="pulse" size={15} />{gettext("Messages, as they pass")}
        </h2>
        <span
          class={[
            "inline-flex items-center gap-1.5 rounded-full bg-white/10 px-[9px] py-0.5 text-[10.5px] font-bold",
            (@standing in [:connected, :failing] && "text-[#4fd39f]") || "text-[#f0b453]"
          ]}
          data-testid="channel-log-live"
        >
          <span class="size-1.5 rounded-full bg-current"></span>
          {pulse(@standing)}
        </span>
        <span class="flex-auto"></span>
        <div
          role="group"
          aria-label={gettext("Which messages")}
          class="flex gap-[3px] rounded-[9px] bg-white/10 p-[3px]"
        >
          <button
            :for={view <- Passed.views()}
            type="button"
            phx-click="log_view"
            phx-value-view={view}
            aria-pressed={to_string(view == @view)}
            data-testid={"channel-log-view-" <> view}
            class={[
              "h-6 cursor-pointer rounded-md border-0 px-2.5 text-[11px] font-bold max-[640px]:h-11",
              (view == @view && "bg-white text-[#17161a]") || "bg-transparent text-[#c9c7d1]"
            ]}
          >
            {view_label(view)}
          </button>
        </div>
      </div>
      <div
        id="channel-log-lines"
        phx-update="stream"
        class={[
          "mt-3 flex flex-col gap-0.5 text-[11px] leading-[1.5]",
          Components.mono_font()
        ]}
      >
        <button
          :for={{id, line} <- @lines}
          id={id}
          type="button"
          phx-click="line"
          phx-value-id={Passed.id(line)}
          class="flex w-full cursor-pointer gap-2.5 rounded-[7px] border-0 bg-transparent px-1.5 py-1 text-left hover:bg-white/5 max-[640px]:flex-wrap max-[640px]:py-2.5"
          data-testid="channel-log-line"
          data-line={Passed.id(line)}
          data-tone={elem(ended(line), 0)}
        >
          <time
            datetime={DateTime.to_iso8601(line.inserted_at)}
            title={Localized.datetime(line.inserted_at)}
            class="w-[104px] flex-none text-[#8a877f]"
          >
            {WorkflowParts.ago(line.inserted_at)}
          </time>
          <span class="min-w-0 flex-auto text-[#c9c7d1] [overflow-wrap:anywhere]">{said(line)}</span>
          <span class={["flex-none", tone(line)]}>{elem(ended(line), 1)}</span>
        </button>
      </div>
      <p :if={is_nil(@count)} class="mx-1.5 my-3.5 text-[11.5px] text-[#8a877f]">
        {gettext("Reading the last messages…")}
      </p>
      <p
        :if={@count == 0}
        class="mx-1.5 my-3.5 text-[11.5px] text-[#8a877f]"
        data-testid="channel-log-none"
      >
        {none(@view)}
      </p>
      <button
        :if={@more?}
        type="button"
        phx-click="log_more"
        data-testid="channel-log-more"
        class="mt-2 h-8 cursor-pointer rounded-[9px] border border-white/15 bg-transparent px-3 text-[11.5px] font-bold text-[#c9c7d1] hover:text-white max-[640px]:h-11"
      >
        {gettext("Show older")}
      </button>
    </Components.dark_block>
    """
  end

  defp pulse(:paused), do: gettext("Paused")
  defp pulse(on) when on in [:connected, :failing], do: gettext("Live")
  defp pulse(:connecting), do: gettext("Being connected")
  defp pulse(_ended), do: gettext("Not connected")

  defp view_label("all"), do: gettext("All")
  defp view_label("waits"), do: gettext("Waits")
  defp view_label("refused"), do: gettext("Refused")

  defp none("all"), do: gettext("Nothing passed yet.")
  defp none(_kept), do: gettext("Nothing of this kind.")

  defp tone(line), do: Map.fetch!(@fg, elem(ended(line), 0))

  # Which way, where, and what it was.
  defp said(%ChannelEvent{state: :refused}),
    do: gettext("in · a request that was not the platform's")

  defp said(%ChannelEvent{} = event),
    do: gettext("in · {$room} · {$what}", room: place(event), what: what(event))

  defp said(%ChannelDelivery{} = delivery),
    do: gettext("out · {$room} · a message", room: Parts.room_name(delivery.room))

  defp said(%held{} = card) when held in [Wait, BotItem] do
    %{from: from, answer?: answer?} = told = Held.told(card)
    words = [room: held_place(told), who: from || gettext("somebody")]

    case answer? do
      true -> gettext("out · {$room} · the answer to {$who}", words)
      false -> gettext("out · {$room} · a step of the workflow {$who} wrote to", words)
    end
  end

  defp held_place(%{room: name}) when is_binary(name) and name != "", do: name
  defp held_place(_told), do: gettext("a room")

  defp place(%{room_name: name}) when is_binary(name) and name != "", do: name
  defp place(_event), do: gettext("a room")

  defp what(%{kind: :press} = event),
    do: gettext("a button was pressed by {$who}", who: who(event))

  defp what(%{kind: :command} = event), do: gettext("a command of {$who}", who: who(event))
  defp what(%{kind: :mention} = event), do: gettext("{$who} named the bot", who: who(event))
  defp what(%{kind: :reply} = event), do: gettext("{$who} answered the bot", who: who(event))
  defp what(%{kind: :direct} = event), do: gettext("{$who} wrote to the bot", who: who(event))
  defp what(%{kind: :added}), do: gettext("the bot was added")
  defp what(%{kind: :removed}), do: gettext("the bot was taken out")
  defp what(event), do: gettext("a message of {$who}", who: who(event))

  defp who(%{from_name: name}) when is_binary(name) and name != "", do: name
  defp who(_event), do: gettext("somebody")

  @doc "How a line ended: its tone and a few words."
  @spec ended(Passed.line()) :: {:ok | :warn | :bad | :mute, String.t()}
  def ended(%ChannelEvent{state: :refused}), do: {:bad, gettext("refused")}
  def ended(%ChannelEvent{state: :waiting}), do: {:warn, gettext("waits")}
  def ended(%ChannelEvent{state: :kept}), do: {:mute, gettext("kept, told to nobody")}

  def ended(%ChannelEvent{taken_by: "automation"}), do: {:ok, gettext("taken by a workflow")}
  def ended(%ChannelEvent{taken_by: "bot"}), do: {:ok, gettext("taken by a bot")}
  def ended(%ChannelEvent{taken_by: by}) when is_binary(by), do: {:ok, gettext("taken")}
  def ended(%ChannelEvent{}), do: {:mute, gettext("nobody waited for it")}

  def ended(%ChannelDelivery{state: :queued}), do: {:warn, gettext("waits")}
  def ended(%ChannelDelivery{state: :sending}), do: {:warn, gettext("being sent")}
  def ended(%ChannelDelivery{state: :sent}), do: {:ok, gettext("sent")}
  def ended(%ChannelDelivery{state: :failed}), do: {:bad, gettext("not delivered")}
  def ended(%ChannelDelivery{state: :uncertain}), do: {:warn, gettext("may have arrived")}

  def ended(%held{} = card) when held in [Wait, BotItem],
    do: {:warn, gettext("waits for {$who}", who: Held.asked(card))}

  attr(:line, :any,
    default: nil,
    doc: "the line that is open, nil for none, `:gone` for one that is not there"
  )

  attr(:accounts, :list, required: true)
  attr(:may_write?, :boolean, required: true)
  attr(:may_decide?, :boolean, required: true, doc: "whether the person may open the decisions")
  attr(:may_bots?, :boolean, required: true, doc: "whether the person may open the bots")

  @doc "The drawer of one line."
  def drawer(assigns) do
    ~H"""
    <Windows.drawer
      id={drawer_id()}
      title={title(@line)}
      sub={sub(@line)}
      icon={if(match?(%ChannelEvent{}, @line), do: "download", else: "upload")}
      ui={UIAdapter}
    >
      <p :if={@line == :gone} class="m-0 text-[13px] font-medium text-[#5c5a54]">
        {gettext("This message is not kept any more.")}
      </p>
      <div :if={is_struct(@line)} class="flex flex-col gap-4" data-testid="channel-line">
        <Components.drawer_section title={gettext("What happened")}>
          <Components.drawer_rows
            rows={rows(@line, account(@accounts, @line))}
            mono={[gettext("Its id")]}
          />
        </Components.drawer_section>
        <Components.drawer_note tone={note_tone(@line)}>{note(@line)}</Components.drawer_note>
        <Components.drawer_section title={gettext("What is kept")}>
          <Components.drawer_list items={kept(@line, account(@accounts, @line))} />
        </Components.drawer_section>
      </div>
      <:footer :if={is_struct(@line, Wait) and @may_decide?}>
        <Components.action_button phx-click={Windows.ask_close(drawer_id())}>
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          navigate={Routes.decisions_path(@line.id)}
          data-testid="channel-line-card"
        >
          {gettext("Open the card")}
        </Components.action_button>
      </:footer>
      <:footer :if={is_struct(@line, BotItem) and @may_bots?}>
        <Components.action_button phx-click={Windows.ask_close(drawer_id())}>
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          navigate={Routes.bot_path(@line.bot_id, "mail")}
          data-testid="channel-line-mailbox"
        >
          {gettext("Open the mailbox")}
        </Components.action_button>
      </:footer>
      <:footer :if={again?(@line) and @may_write?}>
        <Components.action_button phx-click={Windows.ask_close(drawer_id())}>
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          phx-click="line_again"
          phx-value-id={Passed.id(@line)}
          data-testid="channel-line-again"
        >
          {gettext("Send it again")}
        </Components.action_button>
      </:footer>
    </Windows.drawer>
    """
  end

  defp again?(%ChannelDelivery{state: state}), do: state in [:failed, :uncertain]
  defp again?(_line), do: false

  defp title(%ChannelEvent{state: :refused}), do: gettext("A request that was refused")
  defp title(%ChannelEvent{} = event), do: what(event)
  defp title(%ChannelDelivery{}), do: gettext("A message of this site")

  defp title(%held{} = card) when held in [Wait, BotItem] do
    case Held.told(card) do
      %{answer?: true} -> gettext("An answer that waits for a person")
      %{answer?: false} -> gettext("A step that waits for a person")
    end
  end

  defp title(_none), do: gettext("A message")

  defp sub(%{inserted_at: at}), do: Localized.datetime(at)
  defp sub(_none), do: nil

  defp account(accounts, %held{} = card) when held in [Wait, BotItem],
    do: account(accounts, %{account_id: Held.account_id(card)})

  defp account(accounts, %{account_id: id}), do: Enum.find(accounts, &(&1.id == id))

  defp rows(%ChannelEvent{} = event, account) do
    [
      {gettext("Direction"), gettext("Came in")},
      {gettext("Account"), Parts.account_name(account)}
    ] ++
      if(event.state == :refused,
        do: [],
        else: [
          {gettext("Where"), place(event)},
          {gettext("Who"), who(event)},
          {gettext("Came"), gettext("{$count} times", count: event.repeats)}
        ]
      ) ++
      [
        {gettext("Result"), event |> ended() |> elem(1)},
        {gettext("Its proof"),
         if(event.state == :refused,
           do: gettext("wrong or missing, refused before it was read"),
           else: gettext("checked, right")
         )},
        {gettext("Its id"), event.id}
      ]
  end

  defp rows(%ChannelDelivery{} = delivery, account) do
    [
      {gettext("Direction"), gettext("Went out")},
      {gettext("Account"), Parts.account_name(account)},
      {gettext("Where"), Parts.room_name(delivery.room)},
      {gettext("Result"), delivery |> ended() |> elem(1)},
      {gettext("Tried again"), gettext("{$count} times", count: delivery.tries)}
    ] ++
      case delivery do
        %{state: :queued, send_after: %DateTime{} = at} ->
          [{gettext("Not before"), Localized.datetime(at)}]

        _another ->
          []
      end ++ [{gettext("Its id"), delivery.id}]
  end

  defp rows(%held{} = card, account) when held in [Wait, BotItem] do
    told = Held.told(card)

    [
      {gettext("Direction"), gettext("Goes out")},
      {gettext("Account"), Parts.account_name(account)},
      {gettext("Where"), held_place(told)},
      {gettext("Who"), told.from || gettext("somebody")},
      {gettext("Waits for"), Held.asked(card)}
    ]
  end

  defp note(%BotItem{}),
    do:
      gettext(
        "Nobody was answered yet: a person looks first. Why, and what it says, is in the mailbox of the bot."
      )

  defp note(%Wait{}),
    do:
      gettext(
        "Nobody was answered yet: a person looks first. Why, and what it says, is on its card in Decisions."
      )

  # The door keeps the word of `MishkaAutomation.Channels.Proof`.
  defp note(%ChannelEvent{state: :refused, note: "unsigned"}),
    do: gettext("It came without the proof the platform sends with each one. Nobody was told.")

  defp note(%ChannelEvent{state: :refused, note: "old"}),
    do:
      gettext("Its proof is too old, as when somebody sends a caught one again. Nobody was told.")

  defp note(%ChannelEvent{state: :refused}),
    do:
      gettext(
        "Its proof does not match the secret of this account, so it was not the platform, or the secret was changed there."
      )

  defp note(%ChannelEvent{state: :waiting}),
    do: gettext("It is kept, and read when its account and its room are on.")

  defp note(%ChannelEvent{note: note}) when is_binary(note), do: note

  defp note(%ChannelEvent{taken_by: nil}),
    do: gettext("Nothing was started: no workflow waits for a message like this.")

  defp note(%ChannelEvent{}), do: gettext("Something of this site took it.")

  defp note(%ChannelDelivery{state: :uncertain, note: note}),
    do:
      gettext("{$why} Look in the chat before you send it again.",
        why: note || gettext("No answer came, so it may have arrived.")
      )

  defp note(%ChannelDelivery{note: note}) when is_binary(note), do: note
  defp note(%ChannelDelivery{state: :sent}), do: gettext("The chat took all of it.")
  defp note(%ChannelDelivery{}), do: gettext("It is sent after what waits before it in its room.")

  defp note_tone(line) do
    case ended(line) do
      {:bad, _words} -> :danger
      {tone, _words} -> tone
    end
  end

  defp kept(%ChannelEvent{state: :refused}, _account),
    do: [
      %{
        title: gettext("Nothing of what it said"),
        note: gettext("Only when it came and why it was refused.")
      }
    ]

  defp kept(%BotItem{}, _account),
    do: [
      %{
        title: gettext("The reply that is ready"),
        note:
          gettext(
            "Whoever may change the bots sends it, changes it or drops it in the mailbox of the bot."
          )
      }
    ]

  defp kept(%Wait{}, _account),
    do: [
      %{
        title: gettext("Its card"),
        note:
          gettext(
            "Whoever may answer it sees it in Decisions, until it is answered or its time is over."
          )
      }
    ]

  defp kept(_line, account) do
    [
      %{
        title: gettext("The text of the message"),
        note: gettext("For {$count} days, then it is deleted.", count: days(account)),
        tone: :ok
      }
    ]
  end

  defp days(%{keep_days: days}), do: days
  defp days(_none), do: 90
end
