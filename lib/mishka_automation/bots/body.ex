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
  | `tools` | the step's tools, and no other: those that ask first are its `ask_before`, one that is never used is left out |
  | `skills` | the step's skills |
  | `memories` | the memories its searches are kept to |
  | `model`, `fallback` | the step's model and the one for when it is down, else the site's job `default` with its own |
  | `level` | its level |
  | `at_once` | `max_parallel_runs` |
  | `run_minutes` | the run's time limit |
  | `owner` | its owner, who hears of a run that failed |

  A wake hands it `rules` (what people gave it to keep, `MishkaAutomation.Bots.Rules`), `from` (who wrote), `what` (work
  or a question) and `text`, and in a team `parts` (what came back of what it handed on) and `team` (whom it may hand a
  part to, `MishkaAutomation.Bots.Handoffs`). It ends with a `reply`, what it hands on instead (`hand_on`),
  and the notes it answered from, which `MishkaAutomation.Bots.Sources` checks against what its searches
  really found.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Bot, BotTool, Plugins, Run, Scope, Shapes, Workflow}
  alias MishkaAutomation.Bots.{Account, Rules, Teams, Tools}

  require Ash.Query

  @step "bot"
  @agent "ai.agent"
  # How long a card of one of its tools waits; then the bot is told that nobody answered.
  @card_hours 24

  @prompt """
  {{input.rules}}
  {{input.before}}
  {{input.from}} writes to you. It is {{input.what}}.

  {{input.text}}

  {{input.parts}}
  {{input.team}}
  """

  @rules """
  Do this job only. When you are asked for something else, say in one sentence that it is not your job.
  Before you answer a question of fact, search the notes with the tools you have, and answer only from what you find. When the notes do not hold it, say so.
  In "notes" give the note address of each note you answered from, as the search gave it, and nothing else.
  A tool may ask a person first. When they say no, or a tool is refused, say so and do not try another way.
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

  @doc "The tools of `bot` with their policies, by name (`MishkaAutomation.BotTool`). One query."
  @spec tools(Bot.t()) :: [BotTool.t()]
  def tools(%{id: bot_id, site_id: site_id}) do
    BotTool
    |> Ash.Query.filter(bot_id == ^bot_id)
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  @doc "The tools of `bot` its wakes are offered: one it never uses is not, and its account holds nothing for it. One query."
  @spec offered(Bot.t()) :: [BotTool.t()]
  def offered(bot), do: bot |> tools() |> Enum.reject(&(&1.policy == :never))

  @doc """
  After a change of what the bot `bot_id` may use: its account holds what its tools need and nothing else, and its
  workflow offers them, in the caller's transaction.
  """
  @spec uses(String.t(), String.t(), map() | nil) :: {:ok, Workflow.t()} | {:error, term()}
  def uses(bot_id, site_id, person) do
    bot = Ash.get!(Bot, bot_id, tenant: site_id, authorize?: false)
    needs = bot |> offered() |> Enum.map(& &1.name) |> Tools.permissions()

    with :ok <- Account.open(bot.account_id, site_id, needs), do: keep(bot, person)
  end

  @doc """
  Writes the workflow of `bot` and publishes it as `person`, in the caller's transaction. A model that did not
  pass Safety, the bot's own or one of the site's job it uses, refuses it under the bot's `model_id`.
  """
  @spec keep(Bot.t(), map() | nil) :: {:ok, Workflow.t()} | {:error, term()}
  def keep(bot, person) do
    with {:ok, workflow} <- bot |> of() |> lowered(bot, person),
         {:ok, workflow} <- written(workflow, bot) do
      workflow
      |> Changeset.for_update(:publish, %{},
        tenant: bot.site_id,
        actor: of_site(person),
        authorize?: false
      )
      # The refusal is worded here first; the caller's transaction then ends with it.
      |> Ash.update(rollback_on_error?: false)
      |> published()
    end
  end

  # A bot's workflow has no examples, so all that a publish says under that name is about its model.
  defp published({:error, %{errors: [_one | _more] = errors} = invalid}),
    do: {:error, %{invalid | errors: Enum.map(errors, &of_model/1)}}

  defp published(result), do: result

  defp of_model(%{field: :examples, message: message}),
    do: InvalidAttribute.exception(field: :model_id, message: message)

  defp of_model(error), do: error

  # A level that went down on the bot's form is a line of the ledger, as every other way down is.
  defp lowered(%{level: stood} = workflow, %{level: level}, person) when level < stood,
    do:
      write(
        workflow,
        :lower_level,
        %{level: level, reason: gettext("Lowered in its settings.")},
        person
      )

  defp lowered(workflow, _bot, _person), do: {:ok, workflow}

  @doc "Lowers `bot` to `level` through the workflow it runs as, with why. A bot at or below it stays where it is."
  @spec lower(Bot.t(), pos_integer(), String.t(), map() | nil) ::
          {:ok, Workflow.t()} | {:error, term()}
  def lower(bot, level, why, person),
    do: bot |> of() |> write(:lower_level, %{level: level, reason: why}, person)

  @doc """
  Runs `action` of the workflow a bot runs as in the name of `person`, its twin for a master. The rules of the bots let
  them do it, so the workflow's own are not asked: no role in a project reaches it.
  """
  @spec write(Workflow.t(), atom(), map(), map() | nil) :: {:ok, Workflow.t()} | {:error, term()}
  def write(workflow, action, params, person),
    do:
      Scope.update(workflow, action, params, person,
        authorize?: false,
        context: %{warn_on_transaction_hooks?: false}
      )

  @doc """
  Archives or restores the workflow of `bot` with it. Archiving also stops the runs that go or wait:
  the account they act under holds nothing any more. A restored one stands as `stand/2` says.
  """
  @spec move(Bot.t(), :archive | :restore, map() | nil) :: {:ok, term()} | {:error, term()}
  def move(bot, :archive, person) do
    person = of_site(person)

    with {:ok, workflow} <- bot |> of() |> archived(bot.archive_note, person),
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

  # It moves with its bot, in one transaction.
  @moves_with_bot %{warn_on_transaction_hooks?: false}

  defp archived(workflow, reason, person) do
    workflow
    |> Changeset.for_destroy(:archive, %{reason: reason}, as(workflow, person))
    |> Changeset.set_context(@moves_with_bot)
    |> Ash.destroy(return_destroyed?: true)
  end

  defp change(record, action, params, person) do
    record
    |> Changeset.for_update(action, params, as(record, person))
    |> Changeset.set_context(@moves_with_bot)
    |> Ash.update()
  end

  defp as(%{site_id: site_id}, person), do: [tenant: site_id, actor: person, authorize?: false]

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
      "knowledge" => %{"reads" => bot.memories},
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

  @doc """
  The draft of `bot` as one message finds it, for a case of its suite (`MishkaAutomation.AI.Evals.Bot`): the message
  is `input.text`, and what a wake is told beside it is written in. It knows no earlier talk and hands nothing on.
  One query for its tools and one for its rules.
  """
  @spec asked(Bot.t()) :: map()
  def asked(bot) do
    told = %{
      "rules" => Rules.told(bot),
      "before" => "",
      "from" => "Somebody",
      "what" => "a question",
      "parts" => "",
      "team" => ""
    }

    update_in(bot |> draft(), ["steps", Access.at(0), "settings", "prompt"], &filled(&1, told))
  end

  # What people wrote is told as it is: no name in braces of theirs is read as one of ours.
  defp filled(prompt, told),
    do:
      Enum.reduce(told, prompt, fn {name, text}, prompt ->
        String.replace(prompt, "{{input.#{name}}}", String.replace(text, "{{", "{ {"))
      end)

  defp settings(bot) do
    tools = offered(bot)
    {:ok, agent} = Plugins.fetch(:step_types, @agent)

    {:ok, settings} =
      Plugins.values(agent).settings.builder(
        Map.merge(thinks_with(bot), %{
          prompt: @prompt,
          instructions: instructions(bot),
          tools: Enum.map(tools, & &1.name),
          ask_before: for(%{policy: :ask, name: name} <- tools, do: name),
          answered_by: answered_by(bot),
          timeout_hours: @card_hours,
          skills: bot.skills,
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
            },
            %{
              name: "hand_on",
              kind: "list",
              needed: false,
              help:
                "Parts for other bots of your team, when you were told of any: the name, a colon, and what to do. Empty for none."
            }
          ]
        })
      )

    settings |> Shapes.to_data() |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # Its account never signs in, so whoever answers for it says yes or no, or a person who decides cards.
  defp answered_by(%{owner_id: nil}), do: ["permission:admin:dashboard:automation:decision"]
  defp answered_by(%{owner_id: id}), do: ["user:" <> id | answered_by(%{owner_id: nil})]

  defp thinks_with(%{model_id: nil}), do: %{job: "default"}
  defp thinks_with(%{model_id: id} = bot), do: %{model_id: id, fallback_id: bot.fallback_id}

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
