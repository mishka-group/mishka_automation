# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.AnswerShape do
  @moduledoc """
  What an answer to a decision card must say (#30): an approval is `"approved"`, `"rejected"` or
  `"changes"` (words, one of the card's `back_to` steps, and `may_send_back`),
  and a refusal carries the person's words (`"note"`) and, when given, the kind of its reason
  (`"reason_kind"`: `wrong`, `not_now`, `should_not` or `other`); a question's answer is its
  filled-in form, a map, or a refusal as an approval's. The card of a failed group (`recover`) takes
  one of its three ways (`MishkaAutomation.StepType.Recover.ways/0`), never an approval or a refusal.
  Another kind of decision is the step's own to check. The step checks the form itself when the run
  wakes.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.Recover

  @reasons ["wrong", "not_now", "should_not", "other"]

  @impl true
  def validate(changeset, _opts, _context) do
    decision = changeset.data.decision || %{}
    answer = Ash.Changeset.get_argument(changeset, :answer) || %{}

    case answer do
      %{"answer" => "changes"} -> changes(decision, answer)
      _other -> check(decision["kind"], answer)
    end
  end

  # Asking for changes: a card that may be sent back, words that say what, one of its steps.
  defp changes(decision, answer) do
    steps = Enum.map(decision["back_to"] || [], & &1["id"])
    note = answer |> Map.get("note") |> to_string() |> String.trim()
    sendable = decision["kind"] == "approval" and steps != []

    cond do
      not sendable ->
        refuse(:answer, gettext("This card cannot be sent back."))

      decision["may_send_back"] != true ->
        refuse(:answer, gettext("It was sent back as often as it may be. Decide now."))

      note == "" ->
        refuse(:note, gettext("Say what should change."))

      answer["back_to"] not in steps ->
        refuse(:back_to, gettext("Pick a step to send it back to."))

      true ->
        :ok
    end
  end

  defp refuse(field, message), do: {:error, field: field, message: message}

  # Only `:answer` is checked, and it is never atomic.
  @impl true
  def atomic(_changeset, _opts, _context), do: :ok

  @doc "The kinds of reason a refusal may give."
  @spec reasons() :: [String.t()]
  def reasons, do: @reasons

  defp check("question", %{"answer" => form}) when is_map(form), do: :ok
  defp check("question", %{"answer" => "rejected"} = answer), do: check("approval", answer)

  defp check("question", _answer),
    do: {:error, field: :answer, message: gettext("Pick one of the answers first.")}

  defp check("recover", %{"answer" => way}) do
    case way in Recover.ways() do
      true -> :ok
      false -> refuse(:answer, gettext("Pick one: try it again, carry on, or stop the run."))
    end
  end

  defp check("recover", _answer), do: check("recover", %{"answer" => nil})
  defp check(kind, _answer) when kind not in ["approval", "question"], do: :ok
  defp check(_approval, %{"answer" => "approved"}), do: :ok

  defp check(_approval, %{"answer" => "rejected"} = answer) do
    note = answer |> Map.get("note") |> to_string() |> String.trim()
    reason = Map.get(answer, "reason_kind", "other")

    cond do
      note == "" ->
        {:error,
         field: :note,
         message: gettext("A refusal needs a reason, so the workflow can learn from it.")}

      reason not in @reasons ->
        {:error, field: :reason_kind, message: gettext("Pick why it is rejected.")}

      true ->
        :ok
    end
  end

  defp check(_approval, _answer),
    do: {:error, field: :answer, message: gettext("The answer is not approved or rejected.")}
end
