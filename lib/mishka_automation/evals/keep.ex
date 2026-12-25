# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Keep do
  @moduledoc """
  Makes an example of a run a person read (#331): the change of `MishkaAutomation.EvalCandidate :keep`
  and `:master_keep`.

  The run is read again and cleaned again (`MishkaAutomation.Evals.OfRun`), so nothing is kept that no
  rule looked at; a cleaner that cannot run stops the save and is named. The example is written in the
  same transaction with `origin: :run`, named after what it starts with and its run's number. It expects
  what its last model step always owes, every field it names, and the `checks` the person ticked. The
  check of a kind of problem comes after, once the person decided on it
  (`MishkaAutomation.Evals.Proposals`).

  It is one more marked answer for the site's judge (`MishkaAutomation.Evals.Record`).

  A not good run says what was wrong (`problem`): its example starts the same way, and what a good
  answer has is that the problem is gone.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{EvalCandidate, EvalCase, Evals}
  alias MishkaAutomation.Evals.{OfRun, Record}
  alias MishkaAutomationWeb.Run.Words

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    mark = Changeset.get_argument(changeset, :mark)

    changeset
    |> said_wrong(mark)
    |> Changeset.force_change_attributes(%{
      state: mark,
      marked_at: DateTime.utc_now(),
      marked_by_id: actor && actor.id
    })
    |> Changeset.before_action(&made/1)
    |> Changeset.after_action(fn _changeset, candidate ->
      :ok = Evals.changed(Record.subject(), candidate.site_id)
      {:ok, candidate}
    end)
  end

  defp said_wrong(changeset, :not_good) do
    case Changeset.get_attribute(changeset, :problem) do
      nil ->
        Changeset.add_error(changeset,
          field: :problem,
          message: dgettext("errors", "Say what was wrong.")
        )

      _problem ->
        changeset
    end
  end

  defp said_wrong(changeset, _good),
    do: Changeset.force_change_attribute(changeset, :problem, nil)

  # Two people may read the same run at once: the row is locked, and the second is told.
  defp made(%{data: candidate} = changeset) do
    %{state: state} =
      Ash.get!(EvalCandidate, candidate.id,
        tenant: candidate.site_id,
        authorize?: false,
        lock: :for_update
      )

    case state do
      :waiting -> kept(changeset, candidate)
      _read -> Changeset.add_error(changeset, message: dgettext("errors", "It was read already."))
    end
  end

  defp kept(changeset, candidate) do
    with {:ok, read} <- OfRun.read(candidate),
         {:ok, fields} <- OfRun.example(read, Changeset.get_argument(changeset, :input)),
         {:ok, expect} <- expect(read, Changeset.get_argument(changeset, :checks)),
         {:ok, kase} <- written(candidate, read, Map.put(fields, :expect, expect)) do
      Changeset.force_change_attribute(changeset, :case_id, kase.id)
    else
      {:error, error} -> Changeset.add_error(changeset, told(error))
    end
  end

  defp told(label) when is_binary(label),
    do: [
      field: :input,
      message:
        dgettext("errors", "Nothing was kept: \"{$cleaner}\" could not clean it.", cleaner: label)
    ]

  defp told(error), do: error

  defp expect(read, checks) do
    case owes(read) do
      nil -> {:error, no_answer()}
      owed -> {:ok, Enum.uniq_by([owed | checks || []], &{&1["check"], &1["options"]})}
    end
  end

  defp no_answer,
    do: [
      field: :input,
      message: dgettext("errors", "No step of this run was answered by a model.")
    ]

  @doc "What the last model step of `read` owes in every answer, as a case's `expect` keeps it; nil without one."
  @spec owes(OfRun.t()) :: map() | nil
  def owes(read) do
    case read.data |> OfRun.answered(read.definition) |> List.last() do
      nil ->
        nil

      {id, %{"shape" => [_field | _rest]}} ->
        %{"check" => "rule.shape", "options" => %{"step" => id}, "must" => true}

      {id, _step} ->
        %{
          "check" => "rule.called",
          "options" => %{"step" => id, "called" => true},
          "must" => true
        }
    end
  end

  defp written(candidate, read, fields) do
    EvalCase
    |> Changeset.for_create(
      :from_run,
      Map.merge(fields, %{
        suite_id: candidate.suite_id,
        from_run_id: candidate.run_id,
        source: candidate.source,
        name: name(read, fields.input)
      }),
      tenant: candidate.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp name(read, input) do
    number = Words.number(read.candidate.run)
    asks = "workflow.steps" |> Evals.asks(input) |> String.slice(0, 100)
    "#{asks} · #{number}"
  end
end
