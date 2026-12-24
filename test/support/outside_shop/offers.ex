# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Offers do
  @moduledoc "The shop's pack of checks, for every text that names a price."

  use MishkaAutomation.Evals.Pack,
    key: "outside_shop.offers",
    label: "Offers",
    summary: "Every text that names a price.",
    icon: "tag"

  @impl true
  def checks,
    do: [
      %{
        "check" => "rule.length",
        "name" => "Short enough for the shelf",
        "options" => %{"path" => "output.text", "unit" => "letters", "most" => 80},
        "from" => "standard"
      }
    ]
end

defmodule OutsideShop.Offers.Priced do
  @moduledoc "The check: an offer says what it costs."

  use MishkaAutomation.Evals.Grader,
    key: "outside_shop.priced",
    label: "It says a price",
    summary: "The text of an offer names a price in dollars.",
    runs_on: [:step],
    profiles: [:strict],
    pack: "outside_shop.offers"

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"output" => %{"text" => text}}}, _options, _context) do
    case text =~ ~r/\$\d/ do
      true -> Verdict.pass("It says a price.")
      false -> Verdict.fail("It says no price.")
    end
  end

  def grade(_outcome, _options, _context), do: Verdict.no_result("There is no text.")
end
