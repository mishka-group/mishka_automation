# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.AnswerShape do
  @moduledoc """
  What an answer to a decision card must say (#30): an approval is `"approved"` or `"rejected"`,
  and a refusal carries the person's words (`"note"`) and, when given, the kind of its reason
  (`"reason_kind"`: `wrong`, `not_now`, `should_not` or `other`); a question's answer is its
  filled-in form, a map, or a refusal as an approval's. The step checks the form itself when the run wakes.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @reasons ["wrong", "not_now", "should_not", "other"]

  @impl true
  def validate(changeset, _opts, _context) do
    kind = get_in(changeset.data.decision || %{}, ["kind"])
    check(kind, Ash.Changeset.get_argument(changeset, :answer) || %{})
  end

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
