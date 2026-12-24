# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Phones do
  @moduledoc """
  Writes `[phone]` where a phone number stood in a text an eval example is made of (#331): nine to
  fifteen digits after a `+`, or three groups of digits.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.phones",
    label: "Phone numbers",
    summary: "Writes [phone] where a phone number stood."

  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  @impl true
  def clean(text, _context), do: {:ok, PrivateShapes.without_phones(text, "[phone]")}
end
