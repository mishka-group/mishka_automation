# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher.PrivateShapesTest do
  @moduledoc """
  `private_shapes` (#231): a key by the hub's leads, a Bearer value or a web token, an email
  address (not one on a domain kept for examples) and a phone number written the common ways, and
  nothing in dates, prices and order numbers.
  """
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Enricher.PrivateShapes

  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  test "a phone number is written over once, with its country's code or without, and what was written over stays" do
    once = PrivateShapes.written_over("Call +44 20 7946 0958, or 020 7946 0958 in the city.")
    assert once == "Call +1 555 010 0100, or +1 555 010 0100 in the city."
    assert PrivateShapes.written_over(once) == once
  end

  @facts %{title: nil, summary: nil, language: nil, tags: [], private: []}

  test "finds a key by the leads the hub refuses to keep, a Bearer value and a web token" do
    assert PrivateShapes.shapes("The live key is sk_" <> "live_" <> "51Habcdefghijklmnop") == [
             :key
           ]

    assert PrivateShapes.shapes("Use ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ012345 on CI") == [:key]
    assert PrivateShapes.shapes("Authorization: Bearer abcdefghijklmnopqrstuvwx") == [:key]

    assert PrivateShapes.shapes(
             "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N"
           ) == [:key]
  end

  test "finds a private key's block, whole or cut short, and leaves a public one" do
    [head, foot] = for side <- ["BEGIN", "END"], do: "-----#{side} RSA " <> "PRIVATE KEY-----"
    body = String.duplicate("a1B2", 12) <> "\n"

    assert PrivateShapes.shapes(head <> "\n" <> body) == [:key]

    text = "Ours:\n#{head}\n#{body}#{body}#{foot}\nKeep it."
    assert PrivateShapes.without_keys(text) == "Ours:\n[key]\nKeep it."
    assert [_one] = PrivateShapes.keys(text)
    assert PrivateShapes.shapes("-----BEGIN PUBLIC KEY-----\n#{body}") == []
  end

  test "finds an email address and a phone number written the common ways" do
    assert PrivateShapes.shapes("Write to desk@shop.co") == [:email]
    assert PrivateShapes.shapes("Call +971 4 123 4567 after nine") == [:phone]
    assert PrivateShapes.shapes("Call (555) 010-2030") == [:phone]
    assert PrivateShapes.shapes("Call 050 123 4567") == [:phone]

    assert PrivateShapes.shapes(
             "desk@shop.co or +44 20 7946 0958 with sk_" <> "test_" <> "abcdefghijkl"
           ) ==
             [:key, :email, :phone]
  end

  test "an address on a domain kept for examples is not one, any other address is" do
    for text <- [
          "Write to ada@example.com",
          "Write to editor@mail.example.org or bob@example.net",
          "Mail goes from noreply@localhost.test",
          "Try desk@shop.example, x@y.invalid and dev@app.localhost"
        ],
        do: assert(PrivateShapes.shapes(text) == [], text)

    for text <- ["Write to a@b.io", "alice@x.io", "Use bot@mailinator.com", "me@myexample.com"],
        do: assert(PrivateShapes.shapes(text) == [:email], text)

    assert PrivateShapes.shapes("ada@example.com and alice@x.io") == [:email]
  end

  test "reads the title and the headings too, not the pieces alone" do
    piece = %{text: "They take 14 days.", overlap: 0, heading_path: ["Refunds"]}
    enrich = &PrivateShapes.enrich(&1, &2, %{}).private

    assert enrich.(@facts, [piece]) == []
    assert enrich.(%{@facts | title: "Ask desk@shop.co"}, [piece]) == [:email]
    assert enrich.(@facts, [%{piece | heading_path: ["Call 050 123 4567"]}]) == [:phone]
  end

  test "finds nothing in dates, times, prices, versions and one run of digits" do
    for text <- [
          "Refunds take 14 days.",
          "On 2026-12-20 at 12:30 the price was 1,250.00.",
          "Order 123456789012 shipped.",
          "Version 1.20.5 of the app.",
          "The sk_ prefix names a key."
        ],
        do: assert(PrivateShapes.shapes(text) == [], text)
  end

  test "answers the shapes in the facts, never the values" do
    %{private: [:email]} =
      facts = PrivateShapes.enrich(@facts, [%{text: "desk@shop.co"}], %{})

    refute inspect(facts) =~ "desk@"
  end
end
