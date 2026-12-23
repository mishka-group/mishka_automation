# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AnswerSizeTest do
  @moduledoc """
  An answer stays a size an agent can read (`MishkaAutomation.Hub.AnswerSize`): a page that could
  load too many related records is shorter, an answer over the cap holds its first records, and
  each says so with how to ask for less, so a call that reads on misses nothing.
  """
  # The test's tools are plugins on a global event, and the caps are the application's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{AnswerSize, Call}
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.{Book, Entry}
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log
  @books "hub_ledger:book:read"
  @entries "hub_ledger:entry:read"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*"])
    book = Ash.Seed.seed!(Book, %{name: "Ledger"})

    for number <- 1..6,
        do:
          Ash.Seed.seed!(Entry, %{
            site_id: people.site.id,
            book_id: book.id,
            title: "Entry #{number} " <> String.duplicate("x", 500)
          })

    Map.merge(people, %{book: book, caller: caller(people.master, people.site.id, group: "dev")})
  end

  defp book(ctx, args), do: Map.put(args, "filter", %{"id" => %{"eq" => ctx.book.id}})

  test "a page over the biggest answer holds its first records, and reading on finds the rest",
       ctx do
    put_caps(bytes: 2_000)

    first = ctx.caller |> call_tool(@entries) |> assert_allowed()
    assert %{"records" => [_one | _more] = shown, "more" => true, "note" => note} = first
    assert length(shown) < 6
    assert unmarked(note) =~ "the first #{length(shown)} of 6 records"

    ids = read_on(ctx.caller, record_ids(first))
    assert length(ids) == 6
    assert ids == Enum.uniq(ids)
  end

  test "an answer under the caps says nothing and is as the action answered it", ctx do
    answer = ctx.caller |> call_tool(@entries) |> assert_allowed()

    assert length(answer["records"]) == 6
    refute Map.has_key?(answer, "note")
  end

  test "one record too big with its related ones leaves those out and says which", ctx do
    put_caps(bytes: 1_000)

    answer =
      ctx.caller |> call_tool(@books, book(ctx, %{"include" => ["entries"]})) |> assert_allowed()

    assert %{"records" => [%{"name" => "Ledger"} = book], "note" => note} = answer
    refute Map.has_key?(book, "entries")
    assert unmarked(note) =~ "entries was left out"
  end

  test "a relationship longer than include answers says that it goes on", ctx do
    put_env(:hub_include, related: 2)

    answer =
      ctx.caller |> call_tool(@books, book(ctx, %{"include" => ["entries"]})) |> assert_allowed()

    assert %{"records" => [%{"entries" => [_one, _two]}], "note" => note} = answer
    assert unmarked(note) =~ "more entries than include answers"
  end

  test "a page that could load too many related records is shorter" do
    put_caps(related: 100)

    assert AnswerSize.page(50, Book, []) == 50
    assert AnswerSize.page(50, Book, [[:entries]]) == 5
    assert AnswerSize.page(3, Book, [[:entries]]) == 3
    assert AnswerSize.page(50, Book, [[:entries], [:entries, :book]]) == 2
    assert AnswerSize.page(50, Entry, [[:book]]) == 50

    put_caps(related: 10)
    assert AnswerSize.page(50, Book, [[:entries]]) == 1
  end

  test "a workflow's tool step reads its page whole, an agent step as much as it hands on", ctx do
    put_caps(bytes: 2_000)

    assert {:ok, %{"records" => all}} = Call.run(ctx.caller, @entries, %{}, tool_step: true)
    assert length(all) == 6

    assert {:ok, %{"records" => [_one], "more" => true}} =
             Call.run(ctx.caller, @entries, %{}, most: 800)
  end

  defp read_on(caller, ids) do
    answer = caller |> call_tool(@entries, %{"offset" => length(ids)}) |> assert_allowed()
    ids = ids ++ record_ids(answer)
    if answer["more"], do: read_on(caller, ids), else: ids
  end

  defp put_caps(caps), do: put_env(:hub_answer, caps)

  defp put_env(key, given) do
    before = Application.get_env(:mishka_automation, key)
    Application.put_env(:mishka_automation, key, given)

    on_exit(fn ->
      case before do
        nil -> Application.delete_env(:mishka_automation, key)
        kept -> Application.put_env(:mishka_automation, key, kept)
      end
    end)
  end
end
