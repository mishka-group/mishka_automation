# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Body do
  @moduledoc """
  What a bot runs as (#59): one workflow of its own (`MishkaAutomation.Resources.Fragments.WorkflowBot`)
  with one Agent step, the step type registered as `ai.agent`. `keep/2` writes it from the bot and
  publishes it, in the transaction that makes or changes the bot, so a run that goes keeps the
  version it began with and the next wake uses the change.

  | The bot | Its workflow |
  |---|---|
  | `name`, `job`, `words`, `persona` | the step's instructions |
  | `tools` | the step's tools, and no other |
  | `model` | the step's model, else the site's job `default` |
  | `level` | its level |
  | `at_once` | `max_parallel_runs` |
  | `run_minutes` | the run's time limit |
  | `owner` | its owner, who hears of a run that failed |

  A wake hands it `from` (who wrote), `what` (work or a question) and `text`. It ends with a `reply`
  and the notes it answered from, which `MishkaAutomation.Bots.Sources` checks against what its searches
  really found.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, Plugins, Run, Shapes, Workflow}
  alias MishkaAutomation.Bots.Teams

  require Ash.Query

  @step "bot"
  @agent "ai.agent"

  @prompt """
  {{input.from}} writes to you. It is {{input.what}}.

  {{input.text}}
  """

  @rules """
  Do this job only. When you are asked for something else, say in one sentence that it is not your job.
  Before you answer a question of fact, search the notes with the tools you have, and answer only from what you find. When the notes do not hold it, say so.
  In "notes" give the note address of each note you answered from, as the search gave it, and nothing else.
  Never say that you did something no tool did. Answer in the language you were written in, in short plain sentences.
  """

  @doc "The id of the one step of a bot's run."
  @spec step_id() :: String.t()
  def step_id, do: @step

  @doc "The workflow `bot` runs as, or nil. One query."
  @spec of(Bot.t()) :: Workflow.t() | nil
  def of(%{id: bot_id, site_id: site_id}) do
    Workflow
    |> Ash.Query.filter(bot_id == ^bot_id)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "Writes the workflow of `bot` and publishes it as `person`, in the caller's transaction."
  @spec keep(Bot.t(), map() | nil) :: {:ok, Workflow.t()} | {:error, term()}
  def keep(bot, person) do
    with {:ok, workflow} <- bot |> of() |> written(bot) do
      workflow
      |> Changeset.for_update(:publish, %{},
        tenant: bot.site_id,
        actor: of_site(person),
        authorize?: false
      )
      |> Ash.update()
    end
  end

  @doc """
  Archives or restores the workflow of `bot` with it. Archiving also stops the runs that go or wait:
  the account they act under holds nothing any more. A restored one stands as `stand/2` says.
  """
  @spec move(Bot.t(), :archive | :restore, map() | nil) :: {:ok, term()} | {:error, term()}
  def move(bot, :archive, person) do
    person = of_site(person)

    with {:ok, workflow} <- bot |> of() |> change(:archive, %{reason: bot.archive_note}, person),
         :ok <- stopped(workflow, bot, person) do
      {:ok, workflow}
    end
  end

  def move(bot, :restore, person) do
    with {:ok, _workflow} <- bot |> of() |> change(:unarchive, %{}, of_site(person)),
         do: stand(bot, person)
  end

  @doc """
  Pauses the workflow of `bot`, or lets it go on, as the bot stands: it is off while the bot is paused or a
  person holds its team (`MishkaAutomation.BotHold`). Answers whether it is `:on` or `:off`.
  """
  @spec stand(Bot.t(), map() | nil) :: {:ok, :on | :off} | {:error, term()}
  def stand(bot, person) do
    workflow = of(bot)
    stands = if bot.paused_at || Teams.held?(bot.team_id, bot.site_id), do: :off, else: :on

    with {:ok, _workflow} <- stood(workflow, stands, bot, of_site(person)), do: {:ok, stands}
  end

  defp stood(%{state: :active} = workflow, :off, bot, person),
    do: change(workflow, :pause, %{reason: off(bot)}, person)

  defp stood(%{state: :paused} = workflow, :on, _bot, person),
    do: change(workflow, :resume, %{}, person)

  defp stood(workflow, _as_it_is, _bot, _person), do: {:ok, workflow}

  defp off(%{paused_at: nil}), do: gettext("Its team is on hold.")
  defp off(bot), do: bot.pause_note

  defp change(workflow, action, params, person) do
    workflow
    |> Changeset.for_update(action, params,
      tenant: workflow.site_id,
      actor: person,
      authorize?: false
    )
    # It moves with its bot, in one transaction.
    |> Changeset.set_context(%{warn_on_transaction_hooks?: false})
    |> Ash.update()
  end

  defp stopped(workflow, bot, person) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.filter(state in [:held, :queued, :running, :waiting])
    |> Ash.read!(tenant: workflow.site_id, authorize?: false)
    |> Enum.reduce_while(:ok, fn run, :ok ->
      case change(run, :cancel, %{reason: bot.archive_note}, person) do
        {:ok, _run} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  # The version names the person of the site who published it; a master's name is not a site's to read.
  defp of_site(%{site_id: nil}), do: nil
  defp of_site(person), do: person

  defp written(nil, bot),
    do:
      Workflow
      |> Changeset.for_create(:create_for_bot, Map.put(params(bot), :bot_id, bot.id),
        tenant: bot.site_id,
        authorize?: false
      )
      |> Ash.create()

  defp written(workflow, bot),
    do:
      workflow
      |> Changeset.for_update(:keep_for_bot, params(bot), tenant: bot.site_id, authorize?: false)
      |> Ash.update()

  defp params(bot),
    do: %{
      name: bot.name,
      level: bot.level,
      owner_id: bot.owner_id,
      max_parallel_runs: bot.at_once,
      draft: draft(bot)
    }

  @doc "The draft of the workflow `bot` runs as."
  @spec draft(Bot.t()) :: map()
  def draft(bot) do
    %{
      "meta" => %{"name" => bot.name, "description" => bot.job},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => bot.name, "x" => 0, "y" => 0}],
      "limits" => %{"max_run_seconds" => bot.run_minutes * 60, "level" => bot.level},
      "steps" => [
        %{
          "id" => @step,
          "group" => "main",
          "type" => @agent,
          "name" => bot.name,
          "settings" => settings(bot),
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }
  end

  defp settings(bot) do
    {:ok, agent} = Plugins.fetch(:step_types, @agent)

    {:ok, settings} =
      Plugins.values(agent).settings.builder(
        Map.merge(thinks_with(bot), %{
          prompt: @prompt,
          instructions: instructions(bot),
          tools: bot.tools,
          max_tokens: 8_192,
          rounds: 8,
          max_tool_calls: 16,
          max_minutes: bot.run_minutes,
          fields: [
            %{name: "reply", kind: "text", most: 6_000, help: "What you answer."},
            %{
              name: "notes",
              kind: "list",
              needed: false,
              help: "The note address of each note you answered from. Empty for none."
            }
          ]
        })
      )

    settings |> Shapes.to_data() |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp thinks_with(%{model_id: nil}), do: %{job: "default"}
  defp thinks_with(%{model_id: id}), do: %{model_id: id}

  defp instructions(bot) do
    [
      "You are #{bot.name}, a bot of this website.",
      "Your one job: #{bot.job}",
      bot.words,
      bot.persona && "Your tone: #{bot.persona}",
      @rules
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end
end
