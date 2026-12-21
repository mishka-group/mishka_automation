# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Stream do
  @moduledoc "The check `stream`: the model streams its answer in pieces, and the pieces make it whole."

  use MishkaAutomation.AI.Conformance.Check,
    key: "stream",
    label: "A stream",
    summary: "It streams its answer piece by piece.",
    order: 20

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Conformance

  @impl true
  def applies?(_model), do: true

  @impl true
  def run(ctx) do
    {result, pieces} = Conformance.stream(ctx, "Count from one to five in words, on one line.")
    Conformance.judged(result, &judge(&1, pieces))
  end

  defp judge(%{text: text}, [_first | _rest] = pieces) when text != "",
    do:
      {:passed,
       plain(
         "default",
         gettext_noop(
           ".input {$count :number}\n.match $count\none {{It streamed its answer in 1 piece.}}\n* {{It streamed its answer in {$count} pieces.}}"
         ),
         count: length(pieces)
       )}

  defp judge(_answer, _pieces),
    do: {:failed, plain("default", gettext_noop("Its stream held no text."), [])}

  @impl true
  def stand_in(_model), do: [{:text, "one two three four five"}]
end
