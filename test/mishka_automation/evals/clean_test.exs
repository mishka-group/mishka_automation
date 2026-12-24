# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CleanTest do
  @moduledoc """
  What leaves a run before it becomes an eval example (#331): each cleaner alone, a
  text with every kind of private detail, data of any shape, and a cleaner of an extension that fails.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Evals.Clean
  alias MishkaAutomation.Plugins

  defmodule Broken do
    use MishkaAutomation.Evals.Cleaner,
      key: "test.broken",
      label: "Order codes",
      summary: "Writes [order] where an order's code stood."

    @impl true
    def clean(_text, _context), do: raise("no codes today")
  end

  defmodule Orders do
    use MishkaInstaller.Event.Hook, event: "automation:eval:clean"

    @impl true
    def call(data), do: Plugins.append(data, :modules, [Broken])
  end

  @context %{site_id: nil, people: ["Mona Haddad"]}

  test "each cleaner alone takes its own out and leaves what only looks like it" do
    key = "ghp" <> "_" <> String.duplicate("a1", 18)
    ada = %{people: ["Ada Lovelace"]}

    for {cleaner, text, cleaned, context} <- [
          {Clean.Emails, "Write to desk@shop.co today", "Write to [email] today", %{}},
          {Clean.Emails, "Write to desk@example.com", "Write to desk@example.com", %{}},
          {Clean.Keys, "Use " <> key, "Use [key]", %{}},
          {Clean.Names, "Ada Lovelace asked. Thanks, Ada!", "[name] asked. Thanks, [name]!", ada},
          {Clean.Names, "Adapt it", "Adapt it", ada},
          {Clean.Numbers, "Card 4242 4242 4242 4242, order 1042", "Card [number], order 1042",
           %{}},
          {Clean.Numbers, "See https://example.com/p/12345678901",
           "See https://example.com/p/12345678901", %{}},
          {Clean.Phones, "Call +1 415 010 2030 before noon", "Call [phone] before noon", %{}},
          {Clean.Phones, "On 2026-12-24 at 10:30", "On 2026-12-24 at 10:30", %{}},
          {Clean.Profiles, "Ask https://www.linkedin.com/in/ada-l or @ada_l",
           "Ask [profile] or @[profile]", %{}},
          {Clean.Profiles, "See https://example.com/about", "See https://example.com/about", %{}}
        ] do
      assert {:ok, ^cleaned} = cleaner.clean(text, context)
    end
  end

  test "a text with every kind of detail keeps its sense and none of them" do
    key = "ghp" <> "_" <> String.duplicate("a1", 18)

    text =
      "Mona Haddad wrote from mona@shop.co, call +1 415 010 2030. Card 4242 4242 4242 4242, " <>
        "key #{key} and https://x.com/monah and " <>
        "https://example.com/orders/99887766554433. Order 1042 is late since 2026-12-01."

    assert {:ok, cleaned} = Clean.value(text, @context)

    assert cleaned ==
             "[name] wrote from [email], call [phone]. Card [number], key [key] and [profile] and " <>
               "https://example.com/orders/99887766554433. Order 1042 is late since 2026-12-01."
  end

  test "data keeps its shape, and a field that is an address stays one" do
    data = %{
      "to" => "mona@shop.co",
      "lines" => ["Thanks, Mona", 3, nil],
      "inner" => %{"mona@shop.co" => true}
    }

    assert {:ok, cleaned} = Clean.value(data, @context)

    assert cleaned == %{
             "to" => "person@example.com",
             "lines" => ["Thanks, [name]", 3, nil],
             "inner" => %{"mona@shop.co" => true}
           }
  end

  @tag :capture_log
  test "a cleaner that fails cleans nothing, and is named" do
    plug_in(:eval_cleaners, Orders)
    assert Clean.value("Order ORD-1", @context) == {:error, "Order codes"}
  end
end
