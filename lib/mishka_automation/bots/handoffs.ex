# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Handoffs do
  @moduledoc """
  A bot hands a part of an item to another bot of its team and gets it back (#58).

  ## How a part goes and comes back

  A bot in a team is told who else is in it (`told/3`), and ends its wake with its answer or with what it hands on:
  one line for each part, the name of the bot and what to do (`hand_on` of its answer,
  `MishkaAutomation.Bots.Body`). Each line becomes an item of that bot, with this one as its `parent`, and this one
  waits as `:parts` (`hand_on/4`). No run waits meanwhile and no place among its runs at once is held.

  Once every part ended, the item wakes its bot again, with what each came to (`gather/1`), and the bot answers. What
  the item is to its reader stays one item: a part tells whoever wrote nothing.

  ## What the site holds it to, whatever a model says

    * **How deep:** a part is at most `depth` of the team deep (1 to 3).
    * **Never in a circle:** a part never goes to a bot it came through (`through`).
    * **Only in the team:** to a bot of the same team that is neither paused nor archived.
    * **Who asked goes with it:** a part keeps the person, the guest and the room of its item, so the tools of every
      bot on the way are held to them (`MishkaAutomation.Hooks.BotGuest`), and whoever may not read what one bot
      read does not read what another made of it (`needs`).
    * **At most #{5} parts** in one wake.
    * **Three wakes with no answer:** when the third wake hands on again, the item stops (`stuck` of the team): it waits
      for a person, who is told, or goes back to the lead. A lead, and a bot whose team has none, always asks.

  An item that a person moves, answers or closes while its parts are out lets them go (`left_over/1`,
  `MishkaAutomation.Resources.Changes.BotItemParts`): their wakes stop and they end.

  ## Telemetry

    * `[:mishka_cms, :automation_bot, :handed_on]` with `%{count: parts}`, and `:depth` beside the facts of a wake;
    * `[:mishka_cms, :automation_bot, :stuck]` with `:goes`, `:person` or `:lead`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotItem, Run}
  alias MishkaAutomation.Bots.{Mail, Teams, Wakes}

  require Ash.Query

  @handed_on [:mishka_cms, :automation_bot, :handed_on]
  @stuck [:mishka_cms, :automation_bot, :stuck]

  # The parts of one wake, the wakes of one item, and the letters of a part's answer its next wake reads.
  @most 5
  @wakes 3
  @letters 6_000

  @doc "The telemetry events: parts handed on, and an item that woke its bot three times with no answer."
  @spec events() :: [[atom()]]
  def events, do: [@handed_on, @stuck]

  ## What a wake is told

  @doc "What a wake of `bot` for `item` is told of whom it may hand a part to, or an empty text. Two queries, none without a team."
  @spec told(Bot.t(), BotItem.t()) :: String.t()
  def told(bot, item) do
    case mates(bot, item) do
      [] ->
        ""

      mates ->
        lines = Enum.map_join(mates, "\n", &"- #{one_line(&1.name)}: #{one_line(&1.job)}")

        """
        You are in a team. You may hand parts of this to these bots of it, when they are their job and not yours:
        #{lines}
        To hand on, put one line for each part in "hand_on": the name of the bot, a colon, and what to do, with all it needs to know. It sees nothing else of this. At most #{@most} parts. Say in "reply" what you wait for: nobody is told it. You wake again with what came back, and answer then.
        Leave "hand_on" empty when you answer now.
        #{last(item)}
        """
    end
  end

  defp last(%{wakes: before}) when before + 1 >= @wakes,
    do:
      "You woke for this #{before} times before. Answer it now with what you have. If you hand on again, it goes to a person instead."

  defp last(_item), do: ""

  @doc "What a wake for `item` is told of the parts that came back, or an empty text. One query, none at its first wake."
  @spec came(BotItem.t()) :: String.t()
  def came(item) do
    case parts(item) do
      [] ->
        ""

      parts ->
        lines = Enum.map_join(parts, "\n\n", &part/1)
        "You handed parts of this on, and they came back:\n\n" <> lines <> "\n"
    end
  end

  defp part(%{bot: bot} = part),
    do: "#{one_line(bot.name)} was to: #{one_line(part.text)}\n#{came_to(part)}"

  defp came_to(%{state: :answered, answer: answer} = part) when is_binary(answer),
    do: "It answered: " <> String.slice(answer, 0, @letters) <> notes(part.sources)

  defp came_to(%{note: note}) when is_binary(note), do: "It came to nothing: " <> note
  defp came_to(_closed), do: "It came to nothing: a person closed it."

  defp notes([]), do: ""

  defp notes(sources),
    do: "\nIt read these notes: " <> Enum.map_join(sources, ", ", & &1["address"])

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  @doc "The parts of `item` that ended, the oldest first, each with its bot. One query, none for an item that never waited for any."
  @spec parts(BotItem.t()) :: [BotItem.t()]
  def parts(%{trail: []}), do: []

  def parts(item) do
    BotItem
    |> Ash.Query.filter(parent_id == ^item.id and not is_nil(ended_at))
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.load(bot: Ash.Query.select(Bot, [:id, :name]))
    |> Ash.read!(engine(item))
  end

  ## Handing on

  @doc "The bots of its team `bot` may hand a part of `item` to: how deep it is, and whom it came through, count."
  @spec mates(Bot.t(), BotItem.t()) :: [Bot.t()]
  def mates(%{team_id: nil}, _item), do: []

  def mates(bot, item) do
    case Teams.get(bot.team_id, bot.site_id) do
      %{depth: depth} when length(item.through) < depth ->
        above = [bot.id | item.through]

        Bot
        |> Ash.Query.filter(team_id == ^bot.team_id and id not in ^above)
        |> Ash.Query.filter(is_nil(archived_at) and is_nil(paused_at))
        |> Ash.Query.sort(id: :asc)
        |> Ash.read!(engine(bot))

      _deep_enough_or_gone ->
        []
    end
  end

  @doc """
  The parts among `lines` ("Name: what to do") that go to one of `mates`, at most #{@most}. A line for nobody of them is
  dropped.

      iex> mates = [%{name: "Checker"}, %{name: "Checker of links"}]
      iex> picked([" checker of links: Open each link.", "Boss: Pay me.", "Checker:"], mates)
      [{%{name: "Checker of links"}, "Open each link."}]
  """
  @spec picked([String.t()], [map()]) :: [{map(), String.t()}]
  def picked(lines, mates) do
    lines
    |> Enum.filter(&is_binary/1)
    |> Enum.flat_map(&pick(String.split(&1, ":", parts: 2), mates))
    |> Enum.take(@most)
  end

  defp pick([name, text], mates) do
    name = plain_name(name)
    text = String.trim(text)

    case text != "" and Enum.find(mates, &(plain_name(&1.name) == name)) do
      %{} = mate -> [{mate, String.slice(text, 0, 4_000)}]
      _nobody_or_nothing -> []
    end
  end

  defp pick(_no_name, _mates), do: []

  defp plain_name(name), do: name |> one_line() |> String.downcase()

  @doc """
  Hands on what the wake of `item` ended with: `{:ok, item}` once its parts are on their way or it is stuck,
  `:none` when `lines` holds no part a bot of the team may take, so its reply is its answer.
  """
  @spec hand_on(BotItem.t(), [String.t()], Decimal.t() | nil) ::
          {:ok, BotItem.t()} | :none | {:error, term()}
  def hand_on(_item, [], _cost), do: :none

  def hand_on(item, lines, cost) do
    [Bot, BotItem]
    |> Ash.transact(fn -> handed(item, lines, cost) end)
    |> case do
      {:ok, {told, item, measured, more}} ->
        :telemetry.execute(told, measured, Map.merge(more, facts(item)))
        {:ok, item}

      {:ok, stands} when stands == :none ->
        :none

      {:ok, {:as_it_is, item}} ->
        {:ok, item}

      {:error, error} ->
        {:error, error}
    end
  end

  # Two signals of one run: the second finds the item where the first put it.
  defp handed(item, lines, cost) do
    bot = Wakes.locked(item)
    run_id = item.run_id

    case Ash.reload!(item, engine(item)) do
      %{state: :taken, run_id: ^run_id} = item ->
        handed(item, bot, picked(lines, mates(bot, item)), cost)

      moved ->
        {:as_it_is, moved}
    end
  end

  defp handed(_item, _bot, [], _cost), do: :none

  defp handed(%{wakes: wakes} = item, bot, _parts, cost) when wakes >= @wakes,
    do: stuck(item, bot, cost)

  defp handed(item, bot, parts, cost) do
    through = item.through ++ [bot.id]
    Enum.each(parts, fn {mate, text} -> {:ok, _part} = part(item, mate, text, through) end)
    names = Enum.map_join(parts, ", ", fn {mate, _text} -> mate.name end)

    with {:ok, item} <-
           write(item, :handed, %{cost: cost, trail: trail(item, :hand_on, bot, names)}),
         do: {@handed_on, item, %{count: length(parts)}, %{depth: length(through)}}
  end

  defp part(item, mate, text, through) do
    BotItem
    |> Changeset.for_create(
      :hand_on,
      %{
        bot_id: mate.id,
        team_id: item.team_id,
        text: text,
        parent_id: item.id,
        through: through,
        needs: item.needs,
        from_id: item.from_id,
        guest: item.guest,
        guest_name: item.guest_name,
        room: item.room,
        touched: item.touched,
        read_outside: item.read_outside,
        chain: item.chain,
        for_run_id: item.for_run_id,
        max_cost: item.max_cost
      },
      engine(item)
    )
    |> Ash.create()
  end

  ## Three wakes with no answer

  defp stuck(item, bot, cost) do
    team = Teams.get(bot.team_id, bot.site_id)

    case team do
      %{stuck: :lead, lead_id: lead_id} when is_binary(lead_id) and lead_id != bot.id ->
        to_lead(item, bot, lead_id, cost)

      _ask ->
        ask(item, bot, team, cost)
    end
  end

  defp ask(item, bot, team, cost) do
    with {:ok, item} <-
           write(item, :to_person, %{cost: cost, trail: trail(item, :stuck, bot, nil)}) do
      Mail.stuck(item, team)
      {@stuck, item, %{count: 1}, %{goes: :person}}
    end
  end

  # The lead that handed it on hears that it came to nothing; else the lead takes the item.
  defp to_lead(item, bot, lead_id, cost) do
    trail = trail(item, :stuck, bot, nil)

    moved =
      case lead_id in item.through do
        true ->
          write(item, :finish, %{state: :failed, note: no_answer(), cost: cost, trail: trail})

        false ->
          write(item, :pass, %{bot_id: lead_id, cost: cost, trail: trail})
      end

    with {:ok, item} <- moved, do: {@stuck, item, %{count: 1}, %{goes: :lead}}
  end

  defp no_answer,
    do: plain("default", gettext_noop("It woke three times for it and has no answer."), [])

  ## Coming back

  @doc "Wakes the bot of `item` for it once more when every part of it ended; else leaves it as it is."
  @spec gather(BotItem.t()) :: {:ok, BotItem.t()} | {:error, term()}
  def gather(item) do
    [Bot, BotItem]
    |> Ash.transact(fn ->
      _bot = Wakes.locked(item)
      item = Ash.reload!(item, engine(item))

      if item.state == :parts and not open_part?(item),
        do: write(item, :came_back, %{}),
        else: {:ok, item}
    end)
    |> once()
  end

  # What the transaction answered, without its own `:ok` around it.
  defp once({:ok, answered}), do: answered
  defp once({:error, error}), do: {:error, error}

  defp open_part?(item) do
    BotItem
    |> Ash.Query.filter(parent_id == ^item.id and is_nil(ended_at))
    |> Ash.exists?(engine(item))
  end

  @doc "Ends a part whose item goes on without it: its wake stops, and its own parts go the same way."
  @spec left_over(BotItem.t()) :: {:ok, BotItem.t()} | {:error, term()}
  def left_over(item),
    do:
      let_go(
        item,
        plain("default", gettext_noop("What it was a part of went on without it."), [])
      )

  @doc "Ends `item` with `why`, when it did not end yet: its wake stops, and its parts are let go."
  @spec let_go(BotItem.t(), String.t()) :: {:ok, BotItem.t()} | {:error, term()}
  def let_go(item, why) do
    [Bot, BotItem, Run]
    |> Ash.transact(fn ->
      _bot = Wakes.locked(item)
      item = Ash.reload!(item, engine(item))

      if is_nil(item.ended_at),
        do:
          write(item, :finish, %{
            state: :closed,
            answer: nil,
            sources: [],
            note: why,
            cost: Mail.stopped(item, nil)
          }),
        else: {:ok, item}
    end)
    |> once()
  end

  ## What its reader may read

  @doc "The permissions the answer of `item` takes to read: what `own` tools of its bot need, and what made it and its parts."
  @spec needs(BotItem.t(), [String.t()]) :: [String.t()]
  def needs(item, own) do
    item
    |> parts()
    |> Enum.flat_map(& &1.needs)
    |> Enum.concat(item.needs ++ own)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "The sources of the parts of `item` among the addresses `named`: what a bot of the team read is read for the answer too."
  @spec sources(BotItem.t(), [String.t()] | nil) :: [map()]
  def sources(_item, named) when named in [nil, []], do: []

  def sources(item, named) do
    named = named |> Enum.filter(&is_binary/1) |> MapSet.new(&String.trim/1)

    item
    |> parts()
    |> Enum.flat_map(& &1.sources)
    |> Enum.filter(&MapSet.member?(named, &1["address"]))
    |> Enum.uniq_by(& &1["address"])
  end

  # What a bot did stands in the trail as the bot's.
  defp trail(item, did, bot, words) do
    line = did |> Mail.line(nil, words && String.slice(words, 0, 160)) |> Map.put("who", bot.name)
    [line | Enum.reverse(item.trail)] |> Enum.take(50) |> Enum.reverse()
  end

  defp facts(item),
    do: %{
      site_id: item.site_id,
      bot_id: item.bot_id,
      item_id: item.id,
      run_id: item.run_id,
      state: item.state
    }

  defp write(item, action, params) do
    item
    |> Changeset.for_update(action, params, engine(item))
    |> Ash.update()
  end

  defp engine(record), do: [tenant: record.site_id, authorize?: false]
end
