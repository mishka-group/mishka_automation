# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Forget do
  @moduledoc """
  What somebody in a chat wrote to a site goes when they ask for it (#22): `/forget`, or "forget me", which
  `MishkaAutomation.Hooks.BotWords` hears in every room.

  It is one person on one account of a platform, in all its rooms:

  | Goes | Stays |
  |---|---|
  | the words of what they wrote, and their name and number on it | that something was heard, and when |
  | the items of the bots, with their answers; the emptied items themselves a day later | until then, that the bot answered so often today: the limits of a day hold |
  | what a wake and a run they started held: its input, the steps, the turns of its agents, its log, its searches | the run's own row with how it ended and what it cost |
  | the messages the site sent to them alone, and the bots' answers to them | what is not sent yet |
  | the notes a source of Knowledge kept of what they wrote in a room (`MishkaAutomation.Knowledge.Source.ChatRoom`) | the page behind a link they posted, which is not theirs |
  | the link to their account of the site | the account |
  | the name of their private chat | the chat itself, or nobody could answer them |

  What a person of the site decided on a card stays with the card, and a receipt says what an agent did and when, and
  holds no words of a chat. A run of a workflow that still goes is left, and so is what a workflow made of a message, such
  as a ticket. A plugin that keeps words of a chat lets them go on
  `"automation:channel:forget"`, and names in `kept` what it may not.

  What still goes for them is stopped first. A step that ends after it was stopped may write once more, so what a
  wake held is emptied a second time when its item goes (`swept/1`).

  The same goes at night for what was written longer ago than its account keeps it (`old/1`), so the days a bot names
  in its first message are the days of the account.
  """

  alias MishkaAutomation.Bots.{Chat, Mail, Wakes}

  alias MishkaAutomation.{
    AgentTurn,
    Bot,
    BotItem,
    BotTalk,
    ChannelAccount,
    ChannelDelivery,
    ChannelEvent,
    ChannelIdentity,
    ChannelRoom,
    Events,
    KnowledgeCapture,
    KnowledgeNote,
    KnowledgeSearch,
    KnowledgeSourceEntry,
    Run,
    RunEvent,
    Signal,
    StepRun
  }

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Knowledge.Source.ChatRoom

  import MishkaCmsCore.Localized, only: [plain: 3]

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @engine %{private: %{ash_oban?: true}}
  @ended [:succeeded, :failed, :cancelled, :skipped]
  @over [:sent, :failed, :uncertain]
  @at_once 200

  @typedoc "Somebody in a chat, as one account of a platform knows them."
  @type writer :: %{site_id: String.t(), account_id: String.t(), external_id: String.t()}

  @doc "Lets go of everything `writer` wrote. Answers the sentences of the plugins that keep something."
  @spec writer(writer()) :: [String.t()]
  def writer(writer) do
    writer |> open() |> Enum.each(&stop/1)

    {:ok, :ok} =
      Ash.transact([BotItem, Run, ChannelEvent], fn ->
        items = items(writer)
        bots_forget(items, writer)
        runs_forget(woken(items, writer.site_id) ++ started(writer), writer.site_id)
        signals(writer)
        notes_forget(writer)
        chat_forgets(writer, Enum.map(items, & &1.id))
      end)

    plugins(writer)
  end

  @doc """
  Lets go of what the bots of `site_id` were asked in a chat longer ago than its account keeps it (`keep_days`), once
  they are done with it. Answers how many items that were. What an account keeps longer than any item is
  deleted with the item.
  """
  @spec old(String.t()) :: non_neg_integer()
  def old(site_id) do
    ChannelAccount
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(keep_days < ^BotItem.keep_days())
    |> Ash.read!(page: false)
    |> Enum.sum_by(&old_of(&1, 0))
  end

  defp old_of(%{id: id, site_id: site_id, keep_days: days} = account, count) do
    asked =
      BotItem
      |> Ash.Query.filter(contains(event_key, ^id) and is_nil(forgotten_at))
      |> Ash.Query.filter(not is_nil(ended_at) and inserted_at < ago(^days, :day))
      |> Ash.Query.limit(@at_once)
      |> Ash.read!(call(site_id))

    items = with_parts(asked, [])

    {:ok, :ok} =
      Ash.transact([BotItem, Run], fn ->
        empty(
          items,
          plain("default", gettext_noop("This is older than its chat is kept."), []),
          site_id
        )

        items |> woken(site_id) |> runs_forget(site_id)
      end)

    case length(asked) do
      @at_once -> old_of(account, count + length(items))
      _the_last -> count + length(items)
    end
  end

  ## The bots

  defp items(writer), do: writer |> mine() |> Ash.read!(call(writer.site_id)) |> with_parts([])

  # What a bot handed on of it holds its words too, however deep.
  defp with_parts([], all), do: all

  defp with_parts(items, all) do
    [%{site_id: site_id} | _more] = items
    ids = Enum.map(items, & &1.id)

    BotItem
    |> Ash.Query.filter(parent_id in ^ids)
    |> Ash.read!(call(site_id))
    |> with_parts(items ++ all)
  end

  defp mine(%{account_id: account_id, external_id: external_id}) do
    hash = Chat.hash(external_id)

    BotItem
    |> Ash.Query.filter(contains(event_key, ^account_id) and contains(talk, ^hash))
    |> Ash.Query.filter(is_nil(forgotten_at))
  end

  defp open(writer),
    do: writer |> items() |> Enum.filter(&(&1.state in BotItem.open_states()))

  # Each with its bot locked, as whatever else moves an item.
  defp stop(item) do
    {:ok, _cost} =
      Ash.transact([Bot, BotItem, Run], fn ->
        _bot = Wakes.locked(item)

        item
        |> Ash.reload!(call(item.site_id))
        |> Mail.stopped(nil, gettext("Whoever wrote asked to be forgotten."))
      end)
  end

  defp bots_forget(items, %{site_id: site_id}) do
    talks = items |> Enum.map(& &1.talk) |> Enum.uniq()
    empty(items, gone(), site_id)

    BotTalk
    |> Ash.Query.filter(key in ^talks)
    |> destroy(:forget, site_id)
  end

  defp empty(items, text, site_id) do
    BotItem
    |> Ash.Query.filter(id in ^Enum.map(items, & &1.id))
    |> update(:forget, %{text: text}, site_id)
  end

  defp gone, do: plain("default", gettext_noop("Whoever wrote this asked to be forgotten."), [])

  ## What ran

  # An item wakes its bot more than once when it hands parts on, and each run names its item.
  defp woken(items, site_id) do
    ids = Enum.map(items, & &1.id)
    last = for %{run_id: id} when is_binary(id) <- items, do: id

    Run
    |> Ash.Query.filter(id in ^last or fragment("? ->> 'item'", input) in ^ids)
    |> ids(site_id)
  end

  defp started(%{site_id: site_id, account_id: account_id, external_id: external_id}) do
    Run
    |> Ash.Query.filter(started_by_kind == :chat and state in ^@ended)
    |> Ash.Query.filter(
      fragment("? ->> 'account_id'", input) == ^account_id and
        fragment("? ->> 'from_id'", input) == ^external_id
    )
    |> ids(site_id)
  end

  defp ids(query, site_id) do
    query
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.select([:id])
    |> Ash.read!(page: false)
    |> Enum.map(& &1.id)
  end

  defp runs_forget([], _site_id), do: :ok

  defp runs_forget(ids, site_id) do
    Run |> Ash.Query.filter(id in ^ids) |> update(:forget, %{}, site_id)
    StepRun |> Ash.Query.filter(run_id in ^ids) |> update(:forget, %{}, site_id)
    AgentTurn |> Ash.Query.filter(run_id in ^ids) |> update(:forget, %{}, site_id)
    KnowledgeSearch |> Ash.Query.filter(run_id in ^ids) |> update(:forget, %{}, site_id)
    RunEvent |> Ash.Query.filter(run_id in ^ids) |> destroy(:trimmed, site_id)
  end

  @doc "Before the emptied `item` is deleted: empties what a step of its wake wrote after it was stopped."
  @spec swept(BotItem.t()) :: :ok
  def swept(%{forgotten_at: nil}), do: :ok
  def swept(item), do: [item] |> woken(item.site_id) |> runs_forget(item.site_id)

  defp signals(%{site_id: site_id, account_id: account_id, external_id: external_id}) do
    Signal
    |> Ash.Query.filter(
      fragment("? ->> 'account_id'", payload) == ^account_id and
        fragment("? ->> 'from_id'", payload) == ^external_id
    )
    |> destroy(:trimmed, site_id)
  end

  defp notes_forget(%{site_id: site_id, account_id: account_id, external_id: external_id}) do
    kept =
      KnowledgeSourceEntry
      |> Ash.Query.filter(writer == ^ChatRoom.writer(account_id, external_id))
      |> Ash.Query.load(:capture)
      |> Ash.read!(call(site_id))

    notes = Enum.flat_map(kept, &[&1.note_id, &1.capture && &1.capture.note_id])

    KnowledgeNote |> of(notes) |> destroy(:purge, site_id)
    KnowledgeCapture |> of(Enum.map(kept, & &1.capture_id)) |> destroy(:forget, site_id)
    KnowledgeSourceEntry |> of(Enum.map(kept, & &1.id)) |> destroy(:forget, site_id)
  end

  defp of(resource, ids), do: Ash.Query.filter(resource, id in ^Enum.reject(ids, &is_nil/1))

  ## The chat

  defp chat_forgets(%{site_id: site_id, account_id: account_id} = writer, item_ids) do
    external_id = writer.external_id
    private = private(site_id, account_id, external_id)

    ChannelDelivery
    |> Ash.Query.filter(account_id == ^account_id and state in ^@over)
    |> Ash.Query.filter(
      room_id in ^Enum.map(private, & &1.id) or
        fragment("? ->> 'only_for'", message) == ^external_id or
        fragment("split_part(?, ':', 2)", key) in ^item_ids
    )
    |> destroy(:trimmed, site_id)

    ChannelEvent
    |> Ash.Query.filter(account_id == ^account_id and from_external_id == ^external_id)
    |> update(:forget, %{}, site_id)

    ChannelIdentity
    |> Ash.Query.filter(account_id == ^account_id and external_id == ^external_id)
    |> destroy(:trimmed, site_id)

    ChannelRoom
    |> Ash.Query.filter(id in ^Enum.map(private, & &1.id))
    |> update(:forget, %{}, site_id)
  end

  # The rooms where they are alone with the account, which carry their name.
  defp private(site_id, account_id, external_id) do
    heard =
      ChannelEvent
      |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
      |> Ash.Query.filter(account_id == ^account_id and from_external_id == ^external_id)
      |> Ash.Query.filter(room_kind == :direct)
      |> Ash.Query.distinct([:room_external_id])
      |> Ash.Query.select([:room_external_id])
      |> Ash.read!(page: false)
      |> Enum.map(& &1.room_external_id)

    ChannelRoom
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(account_id == ^account_id and kind == :direct and external_id in ^heard)
    |> Ash.read!(page: false)
  end

  ## Plugins

  defp plugins(writer) do
    case Hooks.call(Events.channel_forget(), Map.put(writer, :kept, []), writer.site_id) do
      %{kept: kept} when is_list(kept) -> Enum.filter(kept, &is_binary/1)
      _it_failed -> [gettext("A plugin of the site could not say whether it let go of it.")]
    end
  end

  ## Writing

  defp update(query, action, params, site_id),
    do: query |> Ash.bulk_update(action, params, bulk(site_id)) |> done!()

  defp destroy(query, action, site_id),
    do: query |> Ash.bulk_destroy(action, %{}, bulk(site_id)) |> done!()

  defp done!(%Ash.BulkResult{status: :success}), do: :ok

  defp call(site_id), do: [tenant: site_id, context: @engine, authorize?: false]

  defp bulk(site_id),
    do:
      call(site_id) ++
        [strategy: [:atomic, :stream], return_records?: false, return_errors?: true]
end
