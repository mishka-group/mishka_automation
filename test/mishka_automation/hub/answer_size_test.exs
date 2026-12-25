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
  alias MishkaAutomation.Hub.Page.LongResultsForm
  alias MishkaAutomation.{Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.{Book, Entry}
  alias MishkaCmsCore.Accounts.AdminSite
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

  test "a read a person said yes to is held to the same size", ctx do
    {:ok, _} = StandIns.set_tool_policy(ctx.master, ctx.site.id, Tools.of(@entries), :ask)
    assert {:asked, %{call: call, card: card}} = call_tool(ctx.caller, @entries)

    {:ok, _} =
      Wait
      |> Ash.get!(card, authorize?: false, tenant: ctx.site.id)
      |> Scope.update(:answer, %{answer: %{"answer" => "approved"}}, ctx.master)

    put_caps(bytes: 2_000)
    answer = ctx.caller |> Call.status(call) |> assert_allowed()

    assert %{"records" => [_one | _more] = shown, "more" => true, "note" => note} = answer
    assert length(shown) < 6
    assert unmarked(note) =~ "the first #{length(shown)} of 6 records"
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

  test "a long text of a list is cut and named, and reading on gives the rest of it", ctx do
    long = Enum.map_join(1..4_000, &"#{&1},")

    entry =
      Ash.Seed.seed!(Entry, %{site_id: ctx.site.id, book_id: ctx.book.id, title: "Z" <> long})

    put_caps(bytes: 8_000)
    first = ctx.caller |> call_tool(@entries) |> assert_allowed()
    assert length(first["records"]) == 7
    assert byte_size(JSON.encode!(first["records"])) <= 8_000
    assert unmarked(first["note"]) =~ "Long texts were cut after"
    assert unmarked(first["note"]) =~ "in title: never save such a text back"
    assert %{"title" => cut} = Enum.find(first["records"], &(&1["id"] == entry.id))
    assert unmarked(cut) =~ ~r/… \[cut: \d+ of #{String.length("Z" <> long)} letters\]$/

    one = %{"filter" => %{"id" => %{"eq" => entry.id}}, "fields" => ["title"]}
    assert whole(ctx.caller, one, 0, "") == "Z" <> long
  end

  test "a site that keeps a text's end gets both, and reading on still misses nothing", ctx do
    long = "Z" <> Enum.map_join(1..4_000, &"#{&1},") <> "THE END"
    entry = Ash.Seed.seed!(Entry, %{site_id: ctx.site.id, book_id: ctx.book.id, title: long})
    one = %{"filter" => %{"id" => %{"eq" => entry.id}}, "fields" => ["title"]}

    save!(ctx, %{max: 2_000, how: :ends})
    answer = ctx.caller |> call_tool(@entries, one) |> assert_allowed()
    assert [%{"title" => cut}] = answer["records"]
    assert byte_size(JSON.encode!(answer["records"])) <= 6_000
    assert unmarked(cut) =~ ~r/^Z1,2,.*… \[cut: \d+ of #{String.length(long)} letters\].*THE END$/
    assert whole(ctx.caller, one, 0, "") == long

    save!(ctx, %{max: 2_000, how: :start})
    answer = ctx.caller |> call_tool(@entries, one) |> assert_allowed()
    assert [%{"title" => cut}] = answer["records"]
    assert unmarked(cut) =~ ~r/letters\]$/
  end

  test "a site's own size holds there alone, and one out of range changes nothing", ctx do
    host = AnswerSize.limits()[:bytes]
    assert AnswerSize.of(ctx.site.id) == [bytes: host, ends: false]

    save!(ctx, %{max: 1_000, how: :start})
    assert AnswerSize.of(ctx.site.id)[:bytes] == 3_000
    assert AnswerSize.of(nil)[:bytes] == host

    master = AdminSite.acting(ctx.master, ctx.site.id)
    assert {:error, _refused} = save(master, %{max: 499, how: :start})
    assert AnswerSize.of(ctx.site.id)[:bytes] == 3_000
  end

  defp save!(ctx, given),
    do: {:ok, _saved} = save(AdminSite.acting(ctx.master, ctx.site.id), given)

  defp save(actor, given) do
    LongResultsForm
    |> Ash.Changeset.for_create(:save, given, actor: actor)
    |> Ash.create()
  end

  test "a list leaves out its big objects, unless the call named them" do
    records = for n <- 1..5, do: %{"id" => n, "draft" => Map.new(1..200, &{"k#{&1}", &1})}

    assert {shown, %{objects: ["draft"]} = cut} = AnswerSize.fitted(records, 3_000, [])
    assert Enum.map(shown, & &1["id"]) == [1, 2, 3, 4, 5]
    assert unmarked(AnswerSize.note(cut)) =~ "leaves out draft"

    assert {[%{"draft" => %{}} | _more], %{kept: {_kept, 5}}} =
             AnswerSize.fitted(records, 3_000, [], named: true)

    # One record is answered whole: an object cut in half is no object.
    [record | _rest] = records
    assert {[^record], cut} = AnswerSize.fitted([record], 1_000, [])
    refute Map.has_key?(cut, :objects)
  end

  test "an answer stays under what Claude Code reads without a warning" do
    # 10,000 tokens, about three letters each in JSON.
    assert AnswerSize.limits()[:bytes] <= 30_000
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

  # Reads the title on from where each answer says it was cut.
  defp whole(caller, args, from, read) do
    answer =
      caller |> call_tool(@entries, Map.put(args, "text_from", from)) |> assert_allowed()

    [%{"title" => text}] = answer["records"]

    case Regex.run(~r/go on with text_from (\d+)/, unmarked(answer["note"] || "")) do
      [_said, next] ->
        next = String.to_integer(next)
        whole(caller, args, next, read <> String.slice(text, 0, next - from))

      nil ->
        read <> text
    end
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
