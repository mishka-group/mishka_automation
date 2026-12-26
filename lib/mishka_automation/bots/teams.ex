# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Teams do
  @moduledoc """
  What a team of bots does (#58, `MishkaAutomation.BotTeam`): how it is made and ends, how its holds reach
  its bots, and what its budget says.

  ## Held

  A person holds a team with a `MishkaAutomation.BotHold`. Its bots' workflows are paused with the first one
  (`stand/2`) and go on with the last one lifted, and then take what waited. The team's budget
  holds it too once it is spent: the engine refuses each start (`MishkaAutomation.AI.Hooks.BudgetStart`),
  and the items wait (`MishkaAutomation.Bots.Wakes`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotItem, BotTeam, Budget, Scope}
  alias MishkaAutomation.Bots.{Body, Mail, Templates, Wakes}

  require Ash.Query

  @open BotItem.open_states()

  @doc "The team `id` of `site_id` that is not archived, with `load`, or nil. One query, none for no id."
  @spec get(String.t() | nil, String.t(), [atom()]) :: BotTeam.t() | nil
  def get(id, site_id, load \\ [])
  def get(nil, _site_id, _load), do: nil

  def get(id, site_id, load) do
    BotTeam
    |> Ash.Query.filter(id == ^id and is_nil(archived_at))
    |> Ash.Query.load(load)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "The lead of the team `id`, when it has one and is not archived."
  @spec lead_of(String.t() | nil, String.t()) :: String.t() | nil
  def lead_of(id, site_id) do
    case get(id, site_id) do
      %{lead_id: lead_id} -> lead_id
      nil -> nil
    end
  end

  ## Making one

  @doc "The budget of the month a new `team` starts with."
  @spec budget(BotTeam.t(), map(), map() | nil) :: {:ok, Budget.t()} | {:error, term()}
  def budget(team, %{cap: cap, warn_at: warn_at, at_limit: at_limit}, person) do
    Budget
    |> Changeset.for_create(
      :set,
      %{
        scope: :team,
        scope_id: team.id,
        period: :month,
        cap: cap,
        warn_at: warn_at,
        at_limit: at_limit
      },
      tenant: team.site_id,
      actor: person,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc "The lead a new `team` is made with, made here or taken in; nil for none."
  @spec lead(BotTeam.t(), map(), map() | nil) :: {:ok, Bot.t() | nil} | {:error, term()}
  def lead(team, %{lead_id: id}, person) when is_binary(id) do
    Bot
    |> Ash.Query.filter(id == ^id and is_nil(archived_at))
    |> Ash.read_one!(tenant: team.site_id, authorize?: false)
    |> case do
      %{team_id: nil} = bot -> Scope.update(bot, :move, %{team_id: team.id}, person, quiet())
      _none_or_in_one -> {:error, not_free()}
    end
  end

  def lead(team, %{lead_name: name} = given, person) when is_binary(name) do
    told =
      given[:from]
      |> as_told(team, person)
      |> Map.merge(%{
        name: name,
        model_id: given[:lead_model_id],
        owner_id: team.owner_id,
        level: team.level,
        team_id: team.id
      })

    Scope.create(Bot, :create, told, person, team.site_id, quiet())
  end

  def lead(_team, _given, _person), do: {:ok, nil}

  # The lead of the template the team starts from; else a new lead may search the site's notes, when its maker may.
  defp as_told(from, %{site_id: site_id} = team, person) do
    with %{lead: lead} <- Templates.named(:team, from, site_id),
         %{} = template <- Templates.named(:bot, lead, site_id) do
      Templates.facts(template, person, site_id)
    else
      _no_template ->
        %{job: team.job, tools: Templates.may_have(["knowledge.search"], person, site_id)}
    end
  end

  # It is made with its team, in one transaction.
  defp quiet, do: [context: %{warn_on_transaction_hooks?: false}]

  defp not_free,
    do:
      Ash.Error.Changes.InvalidAttribute.exception(
        field: :lead_id,
        message: gettext("Pick a bot of this site that is in no team.")
      )

  @doc "`team` with `lead` as its lead."
  @spec led(BotTeam.t(), Bot.t() | nil) :: {:ok, BotTeam.t()} | {:error, term()}
  def led(team, nil), do: {:ok, team}

  def led(team, lead) do
    team
    |> Changeset.for_update(:led, %{lead_id: lead.id}, tenant: team.site_id, authorize?: false)
    |> Ash.update()
  end

  ## Held

  @doc """
  After a hold on a team was put on or lifted: the workflows of its bots stand as the team does, and
  once nobody holds it, they take what waited.
  """
  @spec stand(MishkaAutomation.BotHold.t(), map() | nil) :: :ok | {:error, term()}
  def stand(%{team_id: team_id, site_id: site_id}, person) do
    team_id |> bots(site_id) |> each(&stood(&1, person))
  end

  @doc "A bot that came to a team or left one stands as it does now, and what waits for it is in that team's mailbox."
  @spec joined(Bot.t(), map() | nil) :: :ok | {:error, term()}
  def joined(bot, person) do
    bot
    |> open_items()
    |> each(&to_team(&1, bot.team_id))
    |> case do
      :ok -> stood(bot, person)
      error -> error
    end
  end

  defp to_team(item, team_id) do
    item
    |> Changeset.for_update(:to_team, %{team_id: team_id},
      tenant: item.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp stood(bot, person) do
    with {:ok, stands} <- Body.stand(bot, person) do
      if stands == :on, do: Wakes.again(bot), else: :ok
    end
  end

  @doc "Whether a person holds the team `team_id`; never for no team. One query."
  @spec held?(String.t() | nil, String.t()) :: boolean()
  def held?(nil, _site_id), do: false

  def held?(team_id, site_id) do
    BotTeam
    |> Ash.Query.filter(id == ^team_id and exists(holds, true))
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp bots(team_id, site_id) do
    Bot
    |> Ash.Query.filter(team_id == ^team_id and is_nil(archived_at))
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp open_items(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state in ^@open)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
  end

  ## Ending one

  @doc """
  Ends `team` as `person` chose (`mail:` told, moved to another team or closed; `bots:` kept or archived), and lets
  go its budget.
  """
  @spec ended(BotTeam.t(), map(), map() | nil) :: :ok | {:error, term()}
  def ended(team, given, person) do
    with :ok <- mail(team, given, person),
         :ok <- team.id |> bots(team.site_id) |> each(&left(&1, team, given[:bots], person)),
         do: unbudgeted(team)
  end

  defp mail(team, %{mail: :move} = given, person) do
    to = %{team_id: given.to_team_id, bot_id: lead_of(given.to_team_id, team.site_id)}

    team
    |> team_items()
    |> each(fn item ->
      cost = Mail.stopped(item, person)
      Mail.pass(item, Map.put(to, :cost, cost))
    end)
  end

  defp mail(team, given, person) do
    params = %{tell: given[:mail] == :tell, words: String.slice(team.archive_note, 0, 160)}
    team |> team_items() |> each(&Scope.update(&1, :close, params, person, quiet()))
  end

  defp team_items(team) do
    BotItem
    |> Ash.Query.filter(team_id == ^team.id and state in ^@open)
    |> Ash.read!(tenant: team.site_id, authorize?: false)
  end

  defp left(bot, team, :archive, person),
    do: Scope.update(bot, :archive, %{archive_note: team.archive_note}, person, ending())

  defp left(bot, _team, _keep, person),
    do: Scope.update(bot, :move, %{team_id: nil}, person, ending())

  defp ending, do: [context: %{warn_on_transaction_hooks?: false, team_ends: true}]

  defp unbudgeted(team) do
    Budget
    |> Ash.Query.filter(scope == :team and scope_id == ^team.id)
    |> Ash.read!(tenant: team.site_id, authorize?: false)
    |> each(fn budget ->
      budget
      |> Changeset.for_destroy(:remove, %{}, tenant: team.site_id, authorize?: false)
      |> Ash.destroy()
    end)
  end

  defp each(records, fun) do
    Enum.reduce_while(records, :ok, fn record, :ok ->
      case fun.(record) do
        {:error, error} -> {:halt, {:error, error}}
        _done -> {:cont, :ok}
      end
    end)
  end
end
