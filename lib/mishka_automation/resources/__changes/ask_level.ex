# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AskLevel do
  @moduledoc """
  Asks to raise a workflow one level (#56, "Ask to go up"): the workflow must be allowed to ask
  (`MishkaAutomation.Workflow.Trust.may_ask/1`, its evidence read here in one query, and its
  failed step records of its window counted in one more for the card) and `to_id`
  must be a person who may raise it to the next level (`MishkaAutomation.Workflow.Trust.raisers/3`:
  the owner, a master, or a publisher of its project whose ceiling reaches it). Then, in the
  same transaction, it opens a level card on Decisions (`MishkaAutomation.Wait :open_level`): the
  move, why, the measured evidence as the card's proof, and an empty record of the gate's lines a
  person fills in on Trust and budgets. The card names only that person, so the bell tells them
  (`MishkaAutomation.Resources.Notifiers.CountCards`). It ends after its site's `request_days`
  (`MishkaAutomation.Workflow.Trust.rule/1`, its `until`) when nobody answered it.

  The card is the engine's to write, not the asker's: it is opened with no authorization of its
  own once the workflow's `:ask_level` policy has allowed the asker.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Helpers.foreseen(&check(&1, context.actor))
    |> Changeset.before_action(&check(&1, context.actor))
  end

  defp check(changeset, actor) do
    workflow = read(changeset.data)
    to_id = Changeset.get_argument(changeset, :to_id)

    with :ok <- may_ask(workflow),
         {:ok, to} <- raiser(workflow, to_id) do
      Changeset.after_action(changeset, fn _changeset, record ->
        open(record, workflow, to, actor, Changeset.get_argument(changeset, :reason))
      end)
    else
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp read(workflow) do
    Ash.load!(workflow, [:evidence, :shown_state, :open_request_id, project: [:name]],
      authorize?: false,
      tenant: workflow.site_id
    )
  end

  defp may_ask(workflow) do
    case Trust.may_ask(workflow) do
      :ok -> :ok
      {:error, why} -> {:error, :level, refusal(why, workflow.site_id)}
    end
  end

  defp raiser(workflow, to_id) do
    to_level = workflow.level + 1

    case Enum.find(
           Trust.raisers(workflow.site_id, workflow.project_id, to_level),
           &(&1.id == to_id)
         ) do
      nil ->
        {:error, :to_id,
         plain("default", gettext_noop("Choose a person who may raise it to level {$n}."),
           n: to_level
         )}

      person ->
        {:ok, person}
    end
  end

  defp open(record, workflow, to, actor, reason) do
    rule = Trust.rule(workflow.site_id)

    numbers =
      Map.put(
        Trust.numbers(workflow.evidence),
        :failed_steps_week,
        failed_steps(workflow, rule.days)
      )

    now = DateTime.utc_now()
    to_level = workflow.level + 1
    until = DateTime.add(now, rule.request_days, :day)

    card = %{
      "kind" => "approval",
      "prompt" => reason,
      "title" =>
        plain("default", gettext_noop("Raise \"{$name}\" to level {$n}"),
          name: workflow.name,
          n: to_level
        )
        |> String.slice(0, 160),
      "subject" => reason,
      "body" => body(numbers, rule.days),
      "chips" => [
        plain("default", gettext_noop("Level {$from} › {$to}"),
          from: workflow.level,
          to: to_level
        )
      ],
      "proof" => proof(numbers, workflow.site_id),
      "next" => [],
      "back_to" => [],
      "may_send_back" => false,
      "why" =>
        plain(
          "default",
          gettext_noop(
            "Going up needs a person who may raise levels, and a gate with all {$n} lines on record."
          ),
          n: length(Trust.required_lines(Trust.rule(workflow.site_id), to_level))
        ),
      "card_class" => "level",
      "workflow_id" => workflow.id,
      "workflow_name" => workflow.name,
      "project_name" => workflow.project && workflow.project.name,
      "from" => workflow.level,
      "to" => to_level,
      "asked_by_id" => actor && actor.id,
      "asked_by" => MishkaAutomation.People.kept(actor),
      "evidence" => %{},
      "answered_by" => ["user:" <> to.id],
      "expires_at" => DateTime.to_iso8601(until)
    }

    MishkaAutomation.Wait
    |> Changeset.for_create(
      :open_level,
      %{
        workflow_id: workflow.id,
        decision: card,
        title: card["title"],
        asked: card["answered_by"],
        until: until,
        remind_at: Helpers.remind_at(now, Settings.get(workflow.site_id))
      },
      tenant: workflow.site_id,
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, _card} -> {:ok, record}
      {:error, error} -> {:error, error}
    end
  end

  # The failed step records of its runs of the last `days` days (sandbox runs never count): one count,
  # read only when a request opens, so the evidence every page loads stays small.
  defp failed_steps(workflow, days) do
    week = DateTime.add(DateTime.utc_now(), -days, :day)

    MishkaAutomation.StepRun
    |> Ash.Query.filter(
      state == :failed and inserted_at >= ^week and run.workflow_id == ^workflow.id and
        run.sandbox == false
    )
    |> Ash.count!(authorize?: false, tenant: workflow.site_id)
  end

  defp body(numbers, days) do
    plain(
      "default",
      gettext_noop(
        "{$runs} runs at this level, the last {$clean} in a row finished well, {$failed} failed runs and {$steps} failed steps in the last {$days} days."
      ),
      runs: numbers.runs,
      clean: numbers.clean,
      failed: numbers.failed_week,
      steps: numbers.failed_steps_week,
      days: days
    )
  end

  defp proof(numbers, site_id) do
    rule = Trust.rule(site_id)

    [
      %{
        "text" => gettext("Runs at this level"),
        "value" => to_string(numbers.runs),
        "tone" => tone(numbers.runs >= rule.runs)
      },
      %{
        "text" => gettext("Finished well in a row"),
        "value" => to_string(numbers.clean),
        "tone" => tone(numbers.clean >= rule.in_a_row)
      },
      %{
        "text" => gettext("Failed runs, last {$days} days", days: rule.days),
        "value" => to_string(numbers.failed_week),
        "tone" => tone(numbers.failed_week == 0)
      },
      %{
        "text" => gettext("Failed steps, last {$days} days", days: rule.days),
        "value" => to_string(numbers.failed_steps_week),
        "tone" => if(numbers.failed_steps_week == 0, do: "ok", else: "warn")
      }
    ]
  end

  defp tone(true), do: "ok"
  defp tone(false), do: "bad"

  @doc """
  The sentence of why a workflow of `site_id` may not ask to go up, for each reason of
  `Trust.may_ask/1`, with its site's rule.
  """
  @spec refusal(atom(), String.t() | nil) :: String.t()
  def refusal(:top, _site_id), do: gettext("It stands on the highest level already.")
  def refusal(:draft, _site_id), do: gettext("A draft has no evidence yet. Publish it first.")

  def refusal(:paused, _site_id),
    do: gettext("A paused workflow cannot ask to go up. Turn it on again first.")

  def refusal(:archived, _site_id), do: gettext("An archived workflow cannot ask to go up.")

  def refusal(:failing, _site_id),
    do: gettext("It cannot ask to go up while its latest run failed.")

  def refusal(:asked, _site_id), do: gettext("It asked already. The request waits for an answer.")

  def refusal(why, site_id) when why in [:runs, :spread, :in_a_row, :failed] do
    rule = Trust.rule(site_id)

    plain(
      "default",
      gettext_noop(
        "To ask for the next level it needs {$runs} runs at this level over at least {$spread} days, the last {$in_a_row} in a row finished well, and no failed run in the last {$days} days. A run that finished with a warning breaks the row."
      ),
      runs: rule.runs,
      spread: rule.spread_days,
      in_a_row: rule.in_a_row,
      days: rule.days
    )
  end
end
