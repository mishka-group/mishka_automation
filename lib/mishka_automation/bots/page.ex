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
  alias MishkaAutomation.{Bot, BotItem, Model, Scope, Wait}
  alias MishkaAutomation.Bots.Tools
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: Runs
  alias MishkaAutomationWeb.Design
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  require Ash.Query
  require Ash.Sort

  @shown [:state, :numbers, :owner_name, :model, :site]

  @writers ["admin:dashboard:automation:bots:write", "admin:api:automation:bots:write"]

  @readers ["admin:dashboard:automation:bots", "admin:api:automation:bots"] ++ @writers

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

    # An item is counted under its own bot, so every site's bots are counted without a tenant.
    wakes =
      Ash.Sort.expr_sort(
        count(items, query: [filter: taken_at >= ^today], multitenancy: :bypass),
        :integer
      )

    query
    |> Ash.Query.unset(:sort)
    |> Ash.Query.sort([{wakes, :desc}, inserted_at: :desc, id: :desc])
  end

  @doc """
  The numbers over the list of bots `person` sees: `:bots`, `:awake`, and `:mail`, the items no bot
  finished yet. Two queries, of the site alone, or of every site for a master on All sites.
  """
  @spec numbers(map()) :: %{atom() => non_neg_integer()}
  def numbers(%{site_id: site_id} = person) do
    opts = [actor: person, tenant: site_id, authorize?: false]

    {:ok, counted} =
      Bot
      |> every(person)
      |> Ash.Query.filter(is_nil(archived_at))
      |> Ash.aggregate(
        [
          Aggregate.new!(Bot, :bots, :count),
          Aggregate.new!(Bot, :awake, :count, query: Ash.Query.filter(Bot, state == :awake))
        ],
        opts
      )

    mail =
      BotItem
      |> every(person)
      |> Ash.Query.filter(state in [:waiting, :taken])
      |> Ash.count!(opts)

    today = Clock.day_start(DateTime.utc_now(), Runs.zone(site_id))

    asked =
      Wait
      |> Ash.Query.for_read(:engine_read)
      |> Ash.Query.filter(kind == :decision and inserted_at >= ^today)
      |> Ash.Query.filter(exists(BotItem, run_id == parent(run_id)))
      |> Ash.count!(opts)

    Map.merge(counted, %{mail: mail, asked: asked})
  end

  defp every(resource, %{site_id: nil} = person),
    do: Ash.Query.for_read(resource, :master_list, %{}, actor: person)

  defp every(resource, _person), do: Ash.Query.new(resource)

  ## What a form offers

  @doc "The tools a bot may be given, for its form: those the person may use themselves."
  @spec tool_options(map()) :: [{String.t(), String.t()}]
  def tool_options(state) do
    tools = Tools.all()
    beyond = Tools.beyond(tools, AccessPermissions.with_permissions(state.current_user))
    for tool <- tools -- beyond, do: {tool_label(tool), tool}
  end

  @doc "What a tool of a bot does, in a few words."
  @spec tool_label(String.t()) :: String.t()
  def tool_label("knowledge.search"), do: gettext("Search the site's notes")
  def tool_label(name), do: name

  @doc "The levels a bot may work at."
  @spec level_options(map()) :: [{String.t(), String.t()}]
  def level_options(_state),
    do: for(level <- 1..2, do: {Design.level_option(level), to_string(level)})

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
        label: gettext("A question"),
        value: "question",
        description: gettext("It looks it up and answers with its sources.")
      ]
    ]

  @doc "The model a bot thinks with, in words."
  @spec model_text(Bot.t()) :: String.t()
  def model_text(%{model: %Model{name: name}}), do: name
  def model_text(_none), do: gettext("The site's default model")
end
