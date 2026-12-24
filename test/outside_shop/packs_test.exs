# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.PacksTest do
  @moduledoc """
  An extension brings a pack of checks and a check in it (#337), with nothing of Automation changed.
  """
  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Packs

  setup :automation_site

  test "a step uses the shop's pack by its key, and its check runs from the strict profile",
       ctx do
    :ok = plug_in(:check_packs, OutsideShop.Evals.Hooks.Packs)
    :ok = plug_in(:checks, OutsideShop.Evals.Hooks.Checks)

    assert %{name: "Offers", checks: [%{check: "outside_shop.priced"}, %{made: nil}]} =
             ctx.site.id |> Packs.all() |> Enum.find(&(&1.key == "outside_shop.offers"))

    open = &Packs.expand([Packs.ref("outside_shop.offers", &1)], ctx.site.id)
    shelf = %{"check" => "rule.length", "name" => "Short enough for the shelf"}
    assert {[^shelf], []} = shown(open.("standard"))
    assert {[%{"check" => "outside_shop.priced"}, ^shelf], []} = shown(open.("strict"))
  end

  defp shown({checks, off}), do: {Enum.map(checks, &Map.take(&1, ["check", "name"])), off}
end
