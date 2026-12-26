# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page do
  @moduledoc """
  What the pages of the bots read (#38, #59) as the person on them: one bot with everything its page says
  (`bot/2`), the numbers over the list (`numbers/1`), and what their forms offer.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Query.Aggregate

  alias MishkaAutomation.{
    Bot,
    BotHold,
    BotItem,
    BotRule,
    BotTalk,
    BotTeam,
    BotTool,
    ChannelDelivery,
    KnowledgeMemory,
    Model,
    Scope,
    Skill,
    Skills,
    Spend,
    UsageDay,
    Wait
  }

  alias MishkaAutomation.Bots.{Body, Levels, Templates}
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: Runs
  alias MishkaAutomation.TriggerType.Schedule
  alias MishkaAutomationWeb.{Design, FormState}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  require Ash.Query
  require Ash.Sort

  @shown [:state, :numbers, :owner_name, :model, :fallback, :site, :team]
  @team [:held, :started, :numbers, :owner_name, :site, :project, :lead, holds: [:by_name]]

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]

  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers

  @doc "The page parts `data` (`\"dashboard:page_parts\"`) with those `own` answers for its kind, when it is about `page`."
  @spec with_parts(map(), String.t(), (atom() -> [map()])) :: map()
  def with_parts(%{page: page, kind: kind, parts: parts} = data, page, own),
    do: %{data | parts: parts ++ own.(kind)}

  def with_parts(data, _page, _own), do: data

  @doc "The permissions that may make, change and write to a bot."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  @doc "Whether `person` may read the bots: whoever only holds the channels area may not."
  @spec may_read?(map()) :: boolean()
  def may_read?(person), do: AccessPermissions.match?(person, %{}, permissions: @readers)

  @doc "Whether `person` may make, change and write to a bot. No query for a person with their permissions loaded."
  @spec may_write?(map()) :: boolean()
  def may_write?(person), do: AccessPermissions.match?(person, %{}, permissions: @writers)

  @doc "The bot `id` as `person` may read it, with what its page says; nil when it is not here. Two queries and its numbers."
  @spec bot(map(), String.t()) :: Bot.t() | nil
  def bot(person, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %Bot{} = bot <- one(person, id) do
      Ash.load!(bot, @shown, actor: person, tenant: bot.site_id)
    else
      _not_here -> nil
    end
  end

  @doc "What `bot` spent this month of the budget of its team, in whole percents; nil without a team or a budget. One query."
  @spec budget_share(Bot.t()) :: non_neg_integer() | nil
  def budget_share(%{team_id: nil}), do: nil

  def budget_share(%{team_id: team_id, site_id: site_id, numbers: %{spent: spent}}) do
    case Spend.of_teams(site_id, [team_id]) do
      [%{period: :month, cap: cap} | _day] ->
        spent |> Decimal.div(cap) |> Decimal.mult(100) |> Decimal.round() |> Decimal.to_integer()

      _none_of_a_month ->
        nil
    end
  end

  @doc "The team `id` as `person` may read it, with what its page says; nil when it is not here."
  @spec team(map(), String.t()) :: BotTeam.t() | nil
  def team(person, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %BotTeam{} = team} <-
           Ash.get(
             BotTeam,
             id,
             [action: one_read(person), not_found_error?: false] ++
               Scope.opts(person, person.site_id)
           ) do
      Ash.load!(team, @team, actor: person, tenant: team.site_id)
    else
      _not_here -> nil
    end
  end

  # As many teams as fit where other pages show them.
  @duty 4

  @doc """
  The first four teams `person` sees that are not archived, by name, each with its numbers and its bots' states, and how
  many there are in all. The count is a query of its own only when there may be more.
  """
  @spec duty(map()) :: {[BotTeam.t()], non_neg_integer()}
  def duty(person) do
    case working_teams(person) do
      teams when length(teams) < @duty -> {teams, length(teams)}
      teams -> {teams, of_teams(person).teams}
    end
  end

  defp working_teams(person) do
    BotTeam
    |> every(person)
    |> Ash.Query.filter(is_nil(archived_at))
    |> Ash.Query.unset(:sort)
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@duty)
    |> Ash.Query.load([:held, :started, :numbers, bots: working_bots()])
    |> Ash.read!(actor: person, tenant: person.site_id)
  end

  defp working_bots,
    do:
      Bot
      |> Ash.Query.filter(is_nil(archived_at))
      |> Ash.Query.sort(name: :asc)
      |> Ash.Query.load(:state)
      |> Ash.Query.limit(12)

  defp one_read(%{site_id: nil}), do: :master_get
  defp one_read(_person), do: :read

  @doc """
  Where a team stands, of `held`, `started`, its lead and its numbers: `:archived`, `:held` (by a person or by its
  spent budget), `:new` (no lead, or no bot of it ever woke), or `:on_duty`.
  """
  @spec team_state(BotTeam.t()) :: :archived | :held | :new | :on_duty
  def team_state(%{archived_at: %DateTime{}}), do: :archived

  def team_state(%{held: held?, numbers: %{budgets: budgets}} = team) do
    cond do
      held? or Enum.any?(budgets, &(&1.state == :held)) -> :held
      is_nil(team.lead_id) or not team.started -> :new
      true -> :on_duty
    end
  end

  @doc "The bots of `team`, its lead first, each with its state and its numbers."
  @spec members(BotTeam.t(), map()) :: [Bot.t()]
  def members(team, person) do
    Bot
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, team.site_id))
    |> Ash.Query.filter(team_id == ^team.id and is_nil(archived_at))
    |> Ash.Query.limit(60)
    |> Ash.read!()
    |> Ash.load!([model: [:name]], actor: person, tenant: team.site_id)
    |> Enum.sort_by(&{&1.id != team.lead_id, &1.name})
  end

  @doc """
  How many items each folder of the mailbox of `team` holds, of those `person` may read:
  `MishkaAutomation.BotItem.folders/0`, and `"undelivered"`, those of Sent the chat did not take. One query.
  """
  @spec folders(BotTeam.t(), map()) :: %{String.t() => non_neg_integer()}
  def folders(team, person) do
    counts =
      for folder <- [:inbox, :working, :person, :later, :done, :sent],
          do:
            Aggregate.new!(BotItem, folder, :count,
              query: BotItem.in_folder(BotItem, to_string(folder), team.site_id)
            )

    BotItem
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, team.site_id))
    |> Ash.Query.filter(team_id == ^team.id)
    |> Ash.Query.unset([:load, :sort])
    |> Ash.aggregate!([undelivered() | counts], Scope.opts(person, team.site_id))
    |> Map.new(fn {folder, count} -> {Atom.to_string(folder), count} end)
  end

  @doc """
  How many wakes `one`, a team or a bot, had, of those `person` may read: `"all"`, `"asked"` and `"stopped"`
  (`MishkaAutomation.BotItem.wakes/2`). One query.
  """
  @spec wakes(BotTeam.t() | Bot.t(), map()) :: %{String.t() => non_neg_integer()}
  def wakes(%kind{} = one, person) do
    counts =
      for {name, result} <- [all: "all", asked: "asked", stopped: "stopped"],
          do: Aggregate.new!(BotItem, name, :count, query: BotItem.wakes(BotItem, result))

    BotItem
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, one.site_id))
    |> Ash.Query.filter(^[{if(kind == BotTeam, do: :team_id, else: :bot_id), one.id}])
    |> Ash.Query.unset([:load, :sort])
    |> Ash.aggregate!(counts, Scope.opts(person, one.site_id))
    |> Map.new(fn {name, count} -> {Atom.to_string(name), count} end)
  end

  defp undelivered,
    do:
      Aggregate.new!(BotItem, :undelivered, :count,
        query: Ash.Query.filter(BotItem, undelivered == true)
      )

  @doc """
  What the chat did not take of the answer of `item`, as `person` may read and change the chats: the newest message, or nil
  for none or for a person who may not.
  """
  @spec lost(BotItem.t(), map()) :: ChannelDelivery.t() | nil
  def lost(%{undelivered: true, id: id, site_id: site_id}, person) do
    if may_send_again?(person) do
      ChannelDelivery
      |> Ash.Query.filter(state in [:failed, :uncertain])
      |> Ash.Query.filter(fragment("starts_with(?, ?)", key, ^"bot:#{id}:"))
      |> Ash.Query.sort(id: :desc)
      |> Ash.Query.limit(1)
      |> Ash.read_one!(tenant: site_id, authorize?: false)
    end
  end

  def lost(_delivered, _person), do: nil

  @doc "Whether `person` may send a message of a chat again."
  @spec may_send_again?(map()) :: boolean()
  def may_send_again?(person),
    do: AccessPermissions.match?(person, %{}, permissions: ChannelDelivery.writers())

  @doc """
  What stands around `item` in its team, as `person` may read it: the item it is a part of (`:whole`), and what was
  handed on of it (`:part`), oldest first. One query, none for an item that is no part and has none.
  """
  @spec family(BotItem.t(), map()) :: [{:whole | :part, BotItem.t()}]
  def family(%{parent_id: parent_id, trail: trail} = item, person) do
    case parent_id || Enum.find(trail, &(&1["did"] == "hand_on")) do
      nil -> []
      _stands_among_others -> around(item, person)
    end
  end

  defp around(%{id: id, parent_id: parent_id}, person) do
    whole = List.wrap(parent_id)

    BotItem
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, person.site_id))
    |> Ash.Query.filter(parent_id == ^id or id in ^whole)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!()
    |> Enum.map(&{if(&1.id == parent_id, do: :whole, else: :part), &1})
    |> Enum.sort_by(fn {role, _item} -> role == :part end)
  end

  @doc "The item `id` as `person` may read it, or nil when it is not here."
  @spec item(map(), String.t() | nil) :: BotItem.t() | nil
  def item(_person, nil), do: nil

  def item(person, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        BotItem
        |> Ash.Query.for_read(
          Scope.action(person, :list),
          %{},
          Scope.opts(person, person.site_id)
        )
        |> Ash.Query.filter(id == ^id)
        |> Ash.read_one!()

      :error ->
        nil
    end
  end

  @doc "The talk of `item` that a person has, with their name, or nil."
  @spec talk(BotItem.t() | nil, map()) :: BotTalk.t() | nil
  def talk(%{talk: key} = item, person) when is_binary(key) do
    BotTalk
    |> Ash.Query.filter(bot_id == ^item.bot_id and key == ^key)
    |> Ash.Query.load(:by_name)
    |> Ash.read_one!(tenant: item.site_id, authorize?: false, actor: person)
  end

  def talk(_item, _person), do: nil

  @doc "The holds people have on the teams `person` sees, the oldest first, each with its team: the Bots page's Held teams."
  @spec holds(map()) :: [BotHold.t()]
  def holds(person) do
    BotHold
    |> every(person)
    |> Ash.Query.filter(is_nil(lifted_at) and is_nil(team.archived_at))
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.load([:by_name, team: with_site(person)])
    |> Ash.Query.limit(20)
    |> Ash.read!(actor: person, tenant: person.site_id)
  end

  @doc """
  The teams `person` sees whose budget is spent, by name, each with that budget and its `:held`: the other half of the
  Bots page's Held teams. Two queries, and one more for each other site of a master.
  """
  @spec spent_teams(map()) :: [{BotTeam.t(), MishkaAutomation.Budget.t()}]
  def spent_teams(person) do
    teams =
      BotTeam
      |> every(person)
      |> Ash.Query.filter(is_nil(archived_at))
      |> Ash.Query.unset(:load)
      |> Ash.Query.load([:held | with_site(person)])
      |> Ash.read!(actor: person, tenant: person.site_id, page: false)

    for {site_id, theirs} <- Enum.group_by(teams, & &1.site_id),
        budget <- Spend.of_teams(site_id, Enum.map(theirs, & &1.id)),
        Spend.state(budget, budget.spent) == :held,
        team <- theirs,
        team.id == budget.scope_id,
        do: {team, budget}
  end

  # A master on All sites reads teams of many sites, so each says its own.
  defp with_site(%{site_id: nil}), do: [:site]
  defp with_site(_person), do: []

  @doc "The hold `id` as `person` may read it, with its team; nil when it is not here."
  @spec hold(map(), String.t()) :: BotHold.t() | nil
  def hold(person, id) do
    case Ash.get(
           BotHold,
           id,
           [action: one_read(person), not_found_error?: false, load: [:by_name, :team]] ++
             Scope.opts(person, person.site_id)
         ) do
      {:ok, hold} -> hold
      {:error, _not_an_id} -> nil
    end
  end

  @doc "The last 20 holds of `team`, lifted or not, the newest first: what changed."
  @spec changes(BotTeam.t(), map()) :: [BotHold.t()]
  def changes(team, person) do
    BotHold
    |> Ash.Query.filter(team_id == ^team.id)
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.load([:by_name, :lifted_by_name])
    |> Ash.Query.limit(20)
    |> Ash.read!(tenant: team.site_id, authorize?: false, actor: person)
  end

  @doc "What `team` spent on each of the last 14 days of its site, the oldest first. One query, of the day lines."
  @spec days(BotTeam.t()) :: [{Date.t(), Decimal.t()}]
  def days(team) do
    today = Spend.today(team.site_id)
    since = Date.add(today, -13)

    spent =
      UsageDay
      |> Ash.Query.filter(team_id == ^team.id and day >= ^since)
      |> Ash.Query.select([:day, :cost])
      |> Ash.read!(tenant: team.site_id, authorize?: false)
      |> Enum.group_by(& &1.day, & &1.cost)

    for day <- Date.range(since, today),
        do: {day, spent |> Map.get(day, []) |> Enum.reduce(Decimal.new(0), &Decimal.add/2)}
  end

  defp one(%{site_id: nil} = person, id),
    do: Ash.get!(Bot, id, action: :master_get, actor: person, not_found_error?: false)

  defp one(person, id),
    do: Ash.get!(Bot, id, actor: person, tenant: person.site_id, not_found_error?: false)

  @doc "The last items of `bot` that `person` may read, the newest first: its page's Overview. One query."
  @spec latest(Bot.t(), map()) :: [BotItem.t()]
  def latest(bot, person) do
    BotItem
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, bot.site_id))
    |> Ash.Query.filter(bot_id == ^bot.id)
    |> Ash.Query.limit(12)
    |> Ash.read!()
  end

  @doc """
  The bots the person `owner_id` answers for that `person` may read, the most wakes today first
  (`by_wakes/2`); archived ones left out.
  """
  @spec owned(String.t(), map()) :: [Bot.t()]
  def owned(owner_id, person) do
    Bot
    |> Ash.Query.for_read(Scope.action(person, :list), %{}, Scope.opts(person, person.site_id))
    |> Ash.Query.filter(owner_id == ^owner_id and is_nil(archived_at))
    |> by_wakes(person.site_id)
    |> Ash.Query.load(:owner_name)
    |> Ash.Query.limit(20)
    |> Ash.read!()
  end

  @doc """
  The bots of `query` with the most wakes today first, the newest first among as many. Today is the
  day of `site_id`'s time zone, of the global one for nil (every site), as
  `MishkaAutomation.Run.List.zone/1` says.
  """
  @spec by_wakes(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def by_wakes(query, site_id) do
    today = Clock.day_start(DateTime.utc_now(), Runs.zone(site_id))

    # A wake is counted under its own bot, so every site's bots are counted without a tenant.
    wakes =
      Ash.Sort.expr_sort(
        count(wakes, query: [filter: inserted_at >= ^today], multitenancy: :bypass),
        :integer
      )

    query
    |> Ash.Query.unset(:sort)
    |> Ash.Query.sort([{wakes, :desc}, inserted_at: :desc, id: :desc])
  end

  @doc """
  The numbers over the list of bots `person` sees: `:bots`, `:awake` and `:archived` (`of_bots/1`), and `:mail`, the items no bot
  finished yet, `:asked`, `:teams` and `:held`, the teams a person holds. Four queries, of the site alone, or of every site for a master on All sites.
  """
  @spec numbers(map()) :: %{atom() => non_neg_integer()}
  def numbers(%{site_id: site_id} = person) do
    opts = counting(person)

    mail =
      BotItem
      |> every(person)
      |> Ash.Query.filter(state in ^BotItem.open_states())
      |> Ash.count!(opts)

    today = Clock.day_start(DateTime.utc_now(), Runs.zone(site_id))

    asked =
      Wait
      |> Ash.Query.for_read(:engine_read)
      |> Ash.Query.filter(kind == :decision and inserted_at >= ^today)
      |> Ash.Query.filter(exists(BotItem, run_id == parent(run_id)))
      |> Ash.count!(opts)

    person |> of_bots() |> Map.merge(of_teams(person)) |> Map.merge(%{mail: mail, asked: asked})
  end

  @doc "How many bots `person` sees that are not archived (`:bots`), how many are awake (`:awake`), asleep (`:asleep`), held, paused or archived (`:stopped`), and archived (`:archived`). One query."
  @spec of_bots(map()) :: %{atom() => non_neg_integer()}
  def of_bots(person) do
    {:ok, counted} =
      Bot
      |> every(person)
      |> Ash.aggregate(
        [
          Aggregate.new!(Bot, :bots, :count, query: Ash.Query.filter(Bot, is_nil(archived_at))),
          Aggregate.new!(Bot, :awake, :count, query: Ash.Query.filter(Bot, state == :awake)),
          Aggregate.new!(Bot, :asleep, :count, query: Ash.Query.filter(Bot, state == :asleep)),
          Aggregate.new!(Bot, :stopped, :count,
            query: Ash.Query.filter(Bot, state in [:paused, :held, :archived])
          ),
          Aggregate.new!(Bot, :archived, :count,
            query: Ash.Query.filter(Bot, not is_nil(archived_at))
          )
        ],
        counting(person)
      )

    counted
  end

  @doc "How many teams `person` sees (`:teams`), and how many of them a person holds (`:held`). One query."
  @spec of_teams(map()) :: %{atom() => non_neg_integer()}
  def of_teams(person) do
    {:ok, counted} =
      BotTeam
      |> every(person)
      |> Ash.Query.filter(is_nil(archived_at))
      |> Ash.aggregate(
        [
          Aggregate.new!(BotTeam, :teams, :count),
          Aggregate.new!(BotTeam, :held, :count, query: Ash.Query.filter(BotTeam, held == true))
        ],
        counting(person)
      )

    counted
  end

  defp counting(person), do: [actor: person, tenant: person.site_id, authorize?: false]

  defp every(resource, %{site_id: nil} = person),
    do: Ash.Query.for_read(resource, :master_list, %{}, actor: person)

  defp every(resource, _person), do: Ash.Query.new(resource)

  ## What a form offers

  @doc "What a bot may do with a tool, for its form."
  @spec policy_options(map()) :: [{String.t(), String.t()}]
  def policy_options(_state),
    do: for({policy, label} <- policies(), do: {label, to_string(policy)})

  @doc "What a bot may do with a tool, by its policy, in words."
  @spec policies() :: [{:alone | :ask | :never, String.t()}]
  def policies,
    do: [
      {:alone, gettext("Runs alone")},
      {:ask, gettext("Asks first")},
      {:never, gettext("Never")}
    ]

  @doc "The tool `id` of a bot as `person` may read it, or nil when it is not here."
  @spec tool(map(), String.t()) :: BotTool.t() | nil
  def tool(person, id), do: one_of(BotTool, person, id)

  defp one_of(resource, person, id) do
    case Ash.get(
           resource,
           id,
           [action: one_read(person), not_found_error?: false] ++
             Scope.opts(person, person.site_id)
         ) do
      {:ok, record} -> record
      {:error, _not_an_id} -> nil
    end
  end

  @doc "The rule `id` of a bot or a team as `person` may read it, or nil when it is not here."
  @spec rule(map(), String.t()) :: BotRule.t() | nil
  def rule(person, id), do: one_of(BotRule, person, id)

  @doc "The names of the tools of `bot`. One query."
  @spec tool_names(Bot.t()) :: [String.t()]
  def tool_names(bot), do: bot |> Body.tools() |> Enum.map(& &1.name)

  @doc "The skills of `bot`, each its name, its title and whether a step can load it now. Two queries, none for a bot without one."
  @spec bot_skills(Bot.t()) :: [%{name: String.t(), title: String.t(), live?: boolean()}]
  def bot_skills(%{skills: names, site_id: site_id}) do
    for name <- names do
      case Skills.live(site_id, [name]) do
        {:ok, [%{title: title} = live]} -> %{name: name, title: title, live?: not live.off?}
        {:error, _sentence} -> %{name: name, title: name, live?: false}
      end
    end
  end

  @doc "The picker of a skill for a bot: the live ones every workflow of its site may use and it lacks."
  @spec skills(Ash.Query.t(), map()) :: Ash.Query.t()
  def skills(query, state) do
    %{site_id: site_id, has: has} = state.defaults

    query
    |> Ash.Query.filter(is_nil(site_id) or site_id == ^site_id)
    |> Ash.Query.filter(not is_nil(live_version) and is_nil(off_at) and who == :site)
    |> Ash.Query.filter(slug not in ^has)
    |> Ash.Query.sort(title: :asc)
  end

  @doc "The skills of `bot` with the one a form picked, by its name."
  @spec with_skill(Ash.Changeset.t(), Bot.t()) :: %{skills: [String.t()]}
  def with_skill(changeset, bot) do
    skill =
      Ash.get!(Skill, Ash.Changeset.get_attribute(changeset, :skill_id),
        action: :for_site,
        authorize?: false,
        tenant: bot.site_id
      )

    %{skills: Enum.uniq(bot.skills ++ [skill.slug])}
  end

  @doc """
  The memories `bot` is kept to, as `person` reads them: its name, nil for one they may not read or that is gone.
  One query, none for a bot kept to none.
  """
  @spec bot_memories(Bot.t(), map()) :: [%{id: String.t(), name: String.t() | nil}]
  def bot_memories(%{memories: []}, _person), do: []

  def bot_memories(%{memories: ids, site_id: site_id}, person) do
    names =
      KnowledgeMemory
      |> Ash.Query.filter(id in ^ids and kind == :shared)
      |> Ash.Query.select([:id, :name])
      |> Ash.read(actor: person, tenant: site_id)
      |> case do
        {:ok, memories} -> Map.new(memories, &{&1.id, &1.name})
        {:error, %Ash.Error.Forbidden{}} -> %{}
      end

    for id <- ids, do: %{id: id, name: names[id]}
  end

  @doc "The picker of a memory for a bot: those shared with its site it is not kept to yet."
  @spec memories(Ash.Query.t(), map()) :: Ash.Query.t()
  def memories(query, state) do
    %{site_id: site_id, has: has} = state.defaults

    query
    |> Ash.Query.filter(site_id == ^site_id and kind == :shared and id not in ^has)
    |> Ash.Query.sort(name: :asc)
  end

  @doc "The memories of `bot` with the one a form picked."
  @spec with_memory(Ash.Changeset.t(), Bot.t()) :: %{memories: [String.t()]}
  def with_memory(changeset, bot),
    do: %{
      memories: Enum.uniq(bot.memories ++ [Ash.Changeset.get_attribute(changeset, :memory_id)])
    }

  @doc "The names of signals a form offers, those its page knew as it opened (`MishkaAutomation.Bots.Signals.known/1`)."
  @spec signal_options(map()) :: [{String.t(), String.t()}]
  def signal_options(state), do: for(name <- state.defaults[:known] || [], do: {name, name})

  @doc "The signals of `bot` with the one a form named, in small letters as a step sends it."
  @spec with_signal(Ash.Changeset.t(), Bot.t()) :: %{signals: [String.t()]}
  def with_signal(changeset, bot) do
    name =
      changeset |> Ash.Changeset.get_attribute(:signals) |> String.trim() |> String.downcase()

    %{signals: Enum.uniq(bot.signals ++ [name])}
  end

  @doc "The levels a form of a bot or of a new team offers: those it may start at, and what it has. More is asked for."
  @spec level_options(map()) :: [{String.t(), String.t()}]
  def level_options(state) do
    has =
      case state do
        %{form: %{data: %Bot{level: level}}} when is_integer(level) -> level
        _new -> Levels.start()
      end

    for level <- 1..max(has, Levels.start()), do: {Design.level_option(level), to_string(level)}
  end

  @doc "The picker of a bot's model: the models of the form's site that are on."
  @spec models(Ash.Query.t(), map()) :: Ash.Query.t()
  def models(query, state) do
    case MishkaAutomationWeb.Pickers.site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id and is_nil(off_at))
        |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc "Whether a form of a bot names a model of its own; the site's default job has a fallback of its own."
  @spec own_model?(map()) :: boolean()
  def own_model?(state), do: FormState.value(state, :model_id, nil) not in [nil, ""]

  @doc "The picker of the model for when a bot's own is down: every other one."
  @spec fallbacks(Ash.Query.t(), map()) :: Ash.Query.t()
  def fallbacks(query, state) do
    case {models(query, state), FormState.value(state, :model_id, nil)} do
      {query, none} when none in [nil, ""] -> query
      {query, id} -> Ash.Query.filter(query, id != ^id)
    end
  end

  @doc "The picker of a team's project: the projects of the form's site."
  @spec projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def projects(query, state), do: on_site(query, state)

  @doc "The team `bot` leads, or nil: it stays in it, and is not archived, until the team has another lead."
  @spec leads(%{:id => String.t(), optional(atom()) => term()}) :: BotTeam.t() | nil
  def leads(%{id: id, team: %BotTeam{lead_id: id} = team}), do: team
  def leads(_member_or_alone), do: nil

  @doc "The picker of a team: those of the form's site that go on."
  @spec teams(Ash.Query.t(), map()) :: Ash.Query.t()
  def teams(query, state) do
    mine = get_in(state, [Access.key(:defaults, %{}), :own_team_id])

    query
    |> on_site(state)
    |> Ash.Query.filter(is_nil(archived_at))
    |> but(mine)
  end

  @doc "The picker of a team an item is sent on to: `teams/2` with a lead that reads its mail."
  @spec led_teams(Ash.Query.t(), map()) :: Ash.Query.t()
  def led_teams(query, state),
    do:
      query
      |> teams(state)
      |> Ash.Query.filter(not is_nil(lead_id) and is_nil(lead.archived_at))

  @doc "The picker of any bot of the form's site that is not archived, by name."
  @spec bots(Ash.Query.t(), map()) :: Ash.Query.t()
  def bots(query, state),
    do: query |> on_site(state) |> Ash.Query.filter(is_nil(archived_at))

  @doc "The picker of another bot of a team, for an item or to lead: all but the one that has it now."
  @spec others(Ash.Query.t(), map()) :: Ash.Query.t()
  def others(query, state) do
    %{team_id: team_id, holder_id: holder_id} = state.defaults

    query
    |> on_site(state)
    |> Ash.Query.filter(team_id == ^team_id and is_nil(archived_at))
    |> but(holder_id)
  end

  defp but(query, nil), do: query
  defp but(query, id), do: Ash.Query.filter(query, id != ^id)

  @doc "The picker of a bot for a team: those of the form's site that are in none."
  @spec free_bots(Ash.Query.t(), map()) :: Ash.Query.t()
  def free_bots(query, state),
    do: query |> on_site(state) |> Ash.Query.filter(is_nil(team_id) and is_nil(archived_at))

  defp on_site(query, state) do
    case MishkaAutomationWeb.Pickers.site_id(state) do
      nil -> Ash.Query.filter(query, false)
      site_id -> query |> Ash.Query.filter(site_id == ^site_id) |> Ash.Query.sort(name: :asc)
    end
  end

  @doc "What a held team tells whoever writes to it."
  @spec held_mail_options(map()) :: [{String.t(), String.t()}]
  def held_mail_options(_state),
    do: [
      {gettext("Say nothing"), "keep"},
      {gettext("Say that it takes longer"), "tell"}
    ]

  @doc "How deep a part of an item may go in a team."
  @spec depth_options(map()) :: [{String.t(), String.t()}]
  def depth_options(_state),
    do: [
      {gettext("1 deep"), "1"},
      {gettext("2 deep"), "2"},
      {gettext("3 deep"), "3"}
    ]

  @doc "What a bot does that woke three times for one item with no answer."
  @spec stuck_options(map()) :: [{String.t(), String.t()}]
  def stuck_options(_state),
    do: [
      {gettext("It stops and asks the person who answers"), "ask"},
      {gettext("It gives the item back to the lead"), "lead"}
    ]

  @doc "The quiet hours a team may have (`MishkaAutomation.Bots.Quiet`)."
  @spec quiet_options(map()) :: [{String.t(), String.t()}]
  def quiet_options(_state),
    do: [
      {gettext("None"), "none"},
      {gettext("22:00 to 07:00"), "night"},
      {gettext("Weekends"), "weekend"}
    ]

  @schedules ["40 9 * * 1-5", "30 7 * * *", "0 8 * * *", "30 1 * * *"]

  @doc "The schedules a form of a bot offers, and the one it has when that is another."
  @spec schedule_options(map()) :: [{String.t(), String.t()}]
  def schedule_options(state) do
    has =
      case state do
        %{form: %{data: %Bot{schedule: cron}}} when is_binary(cron) -> [cron]
        _none -> []
      end

    [
      {gettext("No schedule: it wakes only when something reaches it"), ""}
      | for(cron <- Enum.uniq(@schedules ++ has), do: {schedule_text(cron), cron})
    ]
  end

  @doc "When a bot's own schedule wakes it, in words: `40 9 * * 1-5` is on working days at 09:40."
  @spec schedule_text(String.t()) :: String.t()
  def schedule_text(cron) do
    case String.split(cron, " ", trim: true) do
      [minute, hour, "*", "*", "1-5"] ->
        gettext("On working days: {$when}",
          when: Schedule.title(%{"cron" => Enum.join([minute, hour, "* * *"], " ")})
        )

      _another ->
        Schedule.title(%{"cron" => cron})
    end
  end

  @doc "The bots a new team may be made with, by the templates of the form's site."
  @spec member_options(map()) :: [{String.t(), String.t()}]
  def member_options(state) do
    site_id = MishkaAutomationWeb.Pickers.site_id(state)
    for template <- Templates.all(:bot, site_id), do: {template.name, template.key}
  end

  @doc "When a new team's budget warns."
  @spec warn_options(map()) :: [{String.t(), String.t()}]
  def warn_options(_state),
    do:
      for(
        share <- [50, 80, 95],
        do: {gettext("{$share} % of it", share: share), to_string(share)}
      )

  @doc "What a new team's budget does once it is spent."
  @spec at_limit_options(map()) :: [{String.t(), String.t()}]
  def at_limit_options(_state),
    do: [
      {gettext("Hold the team and ask its owner with a card"), "ask"},
      {gettext("Move to a cheaper model at the warning, then hold the team"), "cheaper"}
    ]

  @doc "What becomes of an item that is not its team's job."
  @spec away_options() :: [keyword()]
  def away_options,
    do: [
      [
        label: gettext("Send it to another team"),
        value: "send",
        description: gettext("It lands in their mailbox with this thread.")
      ],
      [
        label: gettext("Tell the sender"),
        value: "tell",
        description: gettext("They get a short answer that it is not for this team.")
      ],
      [
        label: gettext("Close it"),
        value: "close",
        description: gettext("Nobody is told. Use this for noise.")
      ]
    ]

  @doc "What whoever wrote an item is told that is not the team's job, unless the person says it another way."
  @spec not_ours() :: String.t()
  def not_ours,
    do: gettext("This is not something I can help with. Please write to the support of the site.")

  @doc "What may be written to a bot."
  @spec kind_options() :: [keyword()]
  def kind_options,
    do: [
      [
        label: gettext("Work"),
        value: "work",
        description: gettext("Something to do. It answers when it is done.")
      ],
      [
        label: gettext("A rule to keep"),
        value: "rule",
        description:
          gettext(
            "It still holds after this talk, for its whole team when it is in one. It needs no wake."
          )
      ],
      [
        label: gettext("A question"),
        value: "question",
        description: gettext("It looks it up and answers with its sources.")
      ]
    ]

  @doc "The model a bot thinks with, in words."
  @spec model_text(Bot.t()) :: String.t()
  def model_text(%{model: %Model{name: name}}), do: name
  def model_text(_none), do: gettext("The site's default model")

  @doc "What answers when the model of a bot is down, in words. One that did not pass Safety answers nothing."
  @spec fallback_text(Bot.t()) :: String.t()
  def fallback_text(%{model_id: nil}),
    do: gettext("if it is down: the fallback of the site's default job")

  def fallback_text(%{fallback: %Model{safety: :failed, name: name}}),
    do: gettext("{$model} did not pass Safety, so it is left out", model: name)

  def fallback_text(%{fallback: %Model{name: name}}),
    do: gettext("if it is down: {$model}", model: name)

  def fallback_text(_none), do: gettext("if it is down: the wake ends without an answer")
end
