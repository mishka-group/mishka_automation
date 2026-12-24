# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.AlikeTest do
  @moduledoc "Which open work is about the same thing as a title, by the words of both (#40)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Alike

  doctest Alike

  defp work(title, more \\ %{}),
    do:
      Map.merge(
        %{kind: :issue, number: 3, title: title, url: "https://example.com", closes: []},
        more
      )

  defp alike?(one, other), do: Alike.among([work(one)], other) != []

  test "titles that share half of their words are alike, whatever their order and case" do
    for {one, other} <- [
          {"The cart loses its lines on a reload", "Cart: lines lost, reload loses them"},
          {"fix(cart): keep lines on reload", "Lines of the cart on reload"},
          {"سلة التسوق تفقد الأسطر", "تفقد الأسطر سلة التسوق"},
          {"Crash", "crash!"}
        ],
        do: assert(alike?(one, other), "#{one} / #{other}")
  end

  test "one word in common, small words or no word at all make nothing alike" do
    for {one, other} <- [
          {"Crash", "Crash on the login page"},
          {"The cart is slow", "The cart loses its lines on a reload"},
          {"Add it to the page", "Is it on the way"},
          {"", ""},
          {"???", "!!!"},
          {"fix", "fix"}
        ],
        do: refute(alike?(one, other), "#{one} / #{other}")
  end

  test "the issue itself is left out, and what is for it is found whatever its title" do
    itself = work("The cart loses its lines", %{number: 12})
    pull = work("Rewrite", %{kind: :pull_request, number: 40, closes: [12]})
    task = work("Something", %{kind: :task, number: 12})
    other = work("Another matter", %{number: 13})

    assert Alike.among([other, itself, pull, task], "The cart loses its lines", 12) == [
             pull,
             task
           ]

    assert Alike.among([itself, pull, task], "The cart loses its lines") == [itself]
  end

  test "the closest comes first" do
    near = work("Cart loses lines on reload")
    far = work("Cart lines are slow on reload of the shop", %{number: 4})
    assert Alike.among([far, near], "The cart loses its lines on reload") == [near, far]
  end
end
