# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Levels do
  @moduledoc """
  The level of a bot and of a team (#58, #59): how much they may do alone.

  A bot runs as a workflow (`MishkaAutomation.Bots.Body`), and that workflow's level is the bot's. So a bot goes up as
  every workflow does (`MishkaAutomation.Resources.Fragments.WorkflowTrust`): somebody asks (`ask/4`), a person who may raise
  levels answers on the card with the evidence of its wakes on record, and the raise ends on its day. It goes
  down at once: by a person, by the end of a raise, or by itself after failed wakes. Each change is in the
  workflow's ledger, and the bot follows it (`follow/2`, on `:level_changed`, in the same transaction).

  ## A team

  A team has one level, and none of its bots works at a higher one. Its lead stands for it:

    * a team asks to go up with the evidence of its lead, which has to stand at the team's level;
    * a raise of the lead raises the team, and the other bots stay where they are;
    * when the raise of the lead ends, or its wakes fail, the team goes down with it, and so does every bot above.
      A person who lowers the lead alone lowers that bot;
    * a person lowers the team (`lower/3`), and with it every bot above the new level.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Bot, BotTeam, LevelChange, Workflow}
  alias MishkaAutomation.Bots.{Body, Teams}
  alias MishkaAutomation.Resources.Changes.AskLevel
  alias MishkaAutomation.Workflow.Trust

  require Ash.Query

  @start 2
  @shown [:evidence, :shown_state, :open_request_id]

  @doc "The highest level a new bot or team starts at. Above it, a level is earned."
  @spec start() :: 2
  def start, do: @start

  @doc "What is said to whoever sets a level that has to be earned."
  @spec earned() :: String.t()
  def earned,
    do:
      gettext(
        "A higher level needs evidence and a person who may raise levels. Ask to go up on its page."
      )

  @doc """
  Whether `bot` may be set to `level` on its form: a lower one always, a higher one only up to where a new bot starts
  and only while its level never moved. At most one query.
  """
  @spec settable?(Bot.t(), pos_integer()) :: boolean()
  def settable?(%{level: now}, level) when level <= now, do: true

  def settable?(%{id: bot_id, site_id: site_id}, level) do
    level <= @start and
      not (LevelChange
           |> Ash.Query.filter(workflow.bot_id == ^bot_id and kind in [:raised, :dropped])
           |> Ash.exists?(tenant: site_id, authorize?: false))
  end

  ## Going up

  @typedoc "Where a bot or a team stands: the workflow whose evidence counts, and whether it may ask now."
  @type standing :: %{
          workflow: Workflow.t() | nil,
          numbers: map(),
          asked?: boolean(),
          may_ask: :ok | {:error, String.t()}
        }

  @doc "Where `record`, a bot or a team, stands, and why it may not ask to go up now. At most three queries and the evidence."
  @spec standing(Bot.t() | BotTeam.t()) :: standing()
  def standing(record) do
    workflow = record |> stands_for() |> workflow()

    %{
      workflow: workflow,
      numbers: Trust.numbers(workflow && workflow.evidence),
      asked?: is_binary(workflow && workflow.open_request_id),
      may_ask: may_ask(record, workflow)
    }
  end

  defp stands_for(%BotTeam{lead_id: nil}), do: nil

  defp stands_for(%BotTeam{lead_id: id, site_id: site_id}),
    do: Ash.get!(Bot, id, tenant: site_id, authorize?: false)

  defp stands_for(%Bot{} = bot), do: bot

  defp workflow(nil), do: nil

  defp workflow(bot) do
    with %Workflow{} = workflow <- Body.of(bot),
         do: Ash.load!(workflow, @shown, tenant: bot.site_id, authorize?: false)
  end

  defp may_ask(record, workflow) do
    case blocked(record, workflow) || Trust.may_ask(workflow) do
      :ok -> :ok
      {:error, why} when is_atom(why) -> {:error, AskLevel.refusal(why, record.site_id)}
      sentence when is_binary(sentence) -> {:error, sentence}
    end
  end

  defp blocked(%{archived_at: %DateTime{}}, _workflow), do: gettext("It is archived.")

  defp blocked(_record, nil),
    do: gettext("A team without a lead has no evidence. Pick its lead first.")

  defp blocked(%BotTeam{} = team, workflow) do
    cond do
      Teams.held?(team.id, team.site_id) ->
        gettext("A held team cannot ask to go up. Lift its holds first.")

      workflow.level != team.level ->
        gettext(
          "Its lead works at level {$level}. The team asks once its lead stands where the team does.",
          level: workflow.level
        )

      true ->
        nil
    end
  end

  defp blocked(%Bot{team_id: team_id} = bot, _workflow) do
    case Teams.get(team_id, bot.site_id) do
      %{level: most} when bot.level >= most ->
        gettext("It works at the level of its team, and never at a higher one. Ask for the team.")

      _below_or_alone ->
        nil
    end
  end

  @doc "Asks `to_id` to raise `record`, a bot or a team, one level: a card in Decisions, as every request to go up."
  @spec ask(Bot.t() | BotTeam.t(), String.t(), String.t(), map() | nil) :: :ok | {:error, term()}
  def ask(record, to_id, why, person) do
    workflow = record |> stands_for() |> workflow()

    with nil <- blocked(record, workflow),
         {:ok, _asked} <-
           Body.write(workflow, :ask_level, %{to_id: to_id, reason: said(record, why)}, person) do
      :ok
    else
      sentence when is_binary(sentence) -> {:error, refused(sentence)}
      {:error, error} -> {:error, error}
    end
  end

  defp said(%BotTeam{name: name}, why),
    do:
      "default"
      |> plain(gettext_noop("For the team {$name}: {$why}"), name: name, why: why)
      |> String.slice(0, 500)

  defp said(_bot, why), do: why

  defp refused(sentence), do: InvalidAttribute.exception(field: :level, message: sentence)

  ## Going down

  @doc "Lowers every bot of `team` that works above its level, with why, as `person`."
  @spec lower(BotTeam.t(), String.t(), map() | nil) :: :ok | {:error, term()}
  def lower(%{id: team_id, level: most, site_id: site_id}, why, person) do
    Bot
    |> Ash.Query.filter(team_id == ^team_id and level > ^most and is_nil(archived_at))
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.reduce_while(:ok, fn bot, :ok ->
      case Body.lower(bot, most, why, person) do
        {:ok, _workflow} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  ## What the ledger says

  @doc """
  The level of a workflow moved (`:level_changed`): when a bot runs as it, the bot works at that level from then on,
  and a team its lead stands for follows. A raise above the level of its team is refused, and the raise with it.
  One query for a workflow of a person.
  """
  @spec follow(map(), String.t()) :: :ok | {:error, term()}
  def follow(%{kind: kind, workflow_id: id} = moved, site_id)
      when kind in [:raised, :dropped, :undone] do
    case Ash.get(Workflow, id,
           action: :read_any,
           tenant: site_id,
           authorize?: false,
           not_found_error?: false,
           load: [bot: [:team]]
         ) do
      {:ok, %{bot: %Bot{} = bot}} -> followed(bot, moved)
      _of_a_person -> :ok
    end
  end

  def follow(_asked_or_made, _site_id), do: :ok

  defp followed(%{team: team} = bot, moved) do
    with :ok <- together(team, bot, moved), do: leveled(bot, moved.level)
  end

  defp together(nil, _bot, _moved), do: :ok

  defp together(%{lead_id: id, level: stood} = team, %{id: id}, %{from: stood} = moved) do
    case moved do
      %{kind: :dropped, by_id: by} when is_binary(by) -> :ok
      _raised_or_by_itself -> with_team(team, moved)
    end
  end

  defp together(%{level: most}, _bot, %{level: level}) when level > most,
    do:
      {:error,
       refused(
         plain(
           "default",
           gettext_noop("Its team works at level {$level}, so it cannot work at a higher one."),
           level: most
         )
       )}

  defp together(_team, _bot, _moved), do: :ok

  defp with_team(team, %{level: level}) do
    with :ok <- leveled(team, level),
         do:
           lower(
             %{team | level: level},
             plain("default", gettext_noop("Its team works at level {$level} now."),
               level: level
             ),
             nil
           )
  end

  defp leveled(%{level: level}, level), do: :ok

  defp leveled(%{site_id: site_id} = record, level) do
    record
    |> Changeset.for_update(:leveled, %{level: level}, tenant: site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _record} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc "What moved the level of `bots`, the newest first: raised, lowered, refused or taken back, with who and why. One query."
  @spec ledger([Bot.t()], map()) :: [LevelChange.t()]
  def ledger([], _person), do: []

  def ledger([%{site_id: site_id} | _more] = bots, person) do
    ids = Enum.map(bots, & &1.id)

    LevelChange
    |> Ash.Query.filter(workflow.bot_id in ^ids and kind != :created)
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.load([:by_text])
    |> Ash.Query.limit(20)
    |> Ash.read!(tenant: site_id, authorize?: false, actor: person, page: false)
  end
end
