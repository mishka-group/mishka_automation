# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.BotSamples do
  @moduledoc """
  The dev seed's bots (`MishkaAutomation.Hooks.Seed`, part `bots`): what the pages of Bots, a team, its mailbox
  and the practice chat need to be tried at once.

    * a team, "Shop desk", with its lead, a budget and the bot "Refund checker", which waits for a person before
      each wake (level 1), and the bot "Page helper" in no team;
    * two notes about the shop the bots find, a rule for the team and one for a bot, and, where the site knows the
      permission, a tool of "Page helper" that asks first;
    * the bot "Shop helper" on the practice chat, with two linked people, a group, and a guest in it who asked for
      a person;
    * items in the mailboxes: one that waits for a card, one that comes back tomorrow, one closed, one to read.

  Every row is made by the resource's own action, as the person who would make it: the master makes the bots and
  the chat, the people write. No model is asked, so it needs no key and costs nothing; what a person writes
  afterwards is answered by the model the site has.

  The practice chat lives in the memory of the server, so its part is made where the server runs (the installer's
  checklist) and is left out elsewhere, as in a mix task; a run on the server then adds it. What is there is left as
  it is, so a second run adds nothing.
  """

  require Ash.Query

  alias MishkaAutomation.{BotTeam, ChannelAccount, ChannelRoom, KnowledgeNote, Provision, Scope}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{Chat, Engine}
  alias MishkaCmsCore.Accounts.Permission
  alias MishkaCmsCore.Dev.Seeds
  alias MishkaCmsCore.Install.Extensions

  @team "Shop desk"
  @redirect "runtime:redirect:create"

  @people [
    {"lena.fischer",
     ["admin:dashboard:automation:bots:write", "admin:dashboard:automation:knowledge"]},
    {"jonas.weber", ["admin:dashboard:automation:bots"]}
  ]

  @jonas %{id: "42", name: "Jonas Weber"}
  @guest %{id: "55", name: "Mona Lindqvist"}

  @notes [
    {"Refunds of the shop",
     "A refund is paid back within fourteen days of the request. A mug that arrived broken is replaced for free, with no need to send it back."},
    {"Opening hours of the shop",
     "The shop is open from nine to six, Monday to Saturday. Orders placed before noon leave the same day."}
  ]

  @doc """
  Seeds the bots on `site_id` as `master` (a user of no site); answers the names of the bots it made, none on a
  second run, and whether it made the chat. `chat?: false` leaves the chat out, also on a running server.
  """
  @spec seed(String.t(), map(), keyword()) :: %{bots: [String.t()], chat: boolean()}
  def seed(site_id, master, opts \\ []) do
    {:ok, _report} = Extensions.install(site_id, Provision.manifest().app, %{}, master)
    [lena, _jonas] = people = Seeds.seed_role_accounts(site_id, @people)
    by = [actor: master, tenant: site_id]

    {team, bots} =
      case team(site_id) do
        nil -> desk(site_id, by, lena)
        %{} = team -> {team, []}
      end

    chat? = Keyword.get(opts, :chat?, serves?()) and not chat_there?(site_id)
    if chat?, do: chat(site_id, master, team, people)

    %{bots: bots, chat: chat?}
  end

  defp team(site_id) do
    BotTeam
    |> Ash.Query.filter(name == @team)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp serves?, do: Application.get_env(:phoenix, :serve_endpoints, false)

  defp chat_there?(site_id) do
    ChannelAccount
    |> Ash.Query.filter(platform == "practice")
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp desk(site_id, by, lena) do
    notes(site_id, by)

    team =
      made(:bot_team, by, name: @team, job: "Answers what customers ask.", lead_name: "Shop lead")

    checker =
      made(:bot, by,
        name: "Refund checker",
        job: "Checks what a refund needs before the desk promises one.",
        level: 1,
        team_id: team.id
      )

    helper = made(:bot, by, name: "Page helper", job: "Keeps the addresses of the pages right.")

    made(:bot_rule, by, team_id: team.id, text: "Never promise a date for a delivery.")
    made(:bot_rule, by, bot_id: helper.id, text: "Say which page you mean, with its address.")
    if permission?(), do: made(:bot_tool, by, bot_id: helper.id, name: @redirect)
    mailbox(site_id, {checker, helper}, lena)

    {team, ["Shop lead", checker.name, helper.name]}
  end

  defp made(kind, by, input),
    do: Generator |> apply(kind, [input ++ by]) |> Generator.generate()

  defp permission? do
    Permission
    |> Ash.Query.filter(name == "admin:dashboard:runtime:redirect")
    |> Ash.exists?(authorize?: false)
  end

  defp notes(site_id, by) do
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site_id)

    there =
      KnowledgeNote
      |> Ash.Query.filter(memory_id == ^memory.id and title in ^Enum.map(@notes, &elem(&1, 0)))
      |> Ash.read!(tenant: site_id, authorize?: false, page: false)
      |> MapSet.new(& &1.title)

    for {title, text} <- @notes,
        not MapSet.member?(there, title),
        do: made(:knowledge_note, by, memory_id: memory.id, title: title, text: text)
  end

  # The rooms get their team once the first words are said, so no wake asks a model.
  defp chat(site_id, master, team, [lena, jonas]) do
    ctx = %{site: %{id: site_id}, admin: master}
    chat = Chat.connect_chat!(ctx)
    :ok = Chat.link!(chat, lena)
    :ok = Chat.link!(chat, jonas, as: @jonas)

    group = Chat.group()
    Chat.say(chat, "@Shop helper good morning!", in: group)
    Chat.say(chat, "@Shop helper I will ask about my order here.", in: group, as: @guest)
    :ok = Engine.drain()

    for room <- Chat.rooms(chat), do: arrange!(room, team, master)
    Chat.say(chat, "@Shop helper talk to a person", in: group, as: @guest)
    :ok = Engine.drain()
  end

  defp arrange!(room, team, master) do
    {:ok, _room} =
      ChannelRoom
      |> Ash.get!(room.id, tenant: room.site_id, authorize?: false)
      |> Scope.update(:arrange, %{team_id: team.id}, master)
  end

  defp mailbox(site_id, {checker, helper}, lena) do
    says = fn person, bot, text, more ->
      made(:bot_item, [actor: person, tenant: site_id], [bot_id: bot.id, text: text] ++ more)
    end

    says.(lena, checker, "Order 1042 came broken. What does its refund need?", kind: :work)
    :ok = Engine.drain()

    says.(lena, helper, "Which pages still point to the old shop?", wake: false)
    says.(lena, helper, "Write the address with a small first letter.", kind: :rule, wake: false)

    later = says.(lena, helper, "Look at the addresses of the spring sale.", wake: false)

    {:ok, _later} =
      Scope.update(
        later,
        :later,
        %{not_before: DateTime.add(DateTime.utc_now(), 1, :day)},
        lena
      )

    closed = says.(lena, checker, "Can you book me a table for lunch?", wake: false)
    {:ok, _closed} = Scope.update(closed, :close, %{say: "That is not a job of the shop."}, lena)
    :ok
  end
end
