# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Emails do
  @moduledoc """
  Writes `[email]` where an email address stood in a text an eval example is made of (#331). An address
  kept for examples (`example.com`) can be nobody's and stays.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.emails",
    label: "Email addresses",
    summary: "Writes [email] where an address stood."

  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  @impl true
  def clean(text, _context), do: {:ok, PrivateShapes.without_emails(text, "[email]")}
end
