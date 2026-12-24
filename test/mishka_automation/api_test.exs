# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.APITest do
  @moduledoc """
  What an extension calls (`MishkaAutomation.API`, #45), as the extension of `usage-rules.md` does,
  whose code is compiled from that page: it starts a run, sends a signal, asks a person and hears
  the answer, keeps and searches notes and reads what was spent, each on its own site; every call
  is `:not_available` on a site that switched Automation off, and the page's extension compiles
  with no warning and draws no button when there is no Automation at all.
  """

  # The hook of the page's extension is on a global event, and the modules it is made of are the node's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureIO, only: [with_io: 2]

  alias MishkaAutomation.{API, Wait}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.Spend

  defmodule MyShop do
    @moduledoc false
    def refund!(order_id), do: send(:api_test, {:refunded, order_id})
  end

  @rules "usage-rules.md"
  @asks "permission:admin:dashboard:my_shop:refunds"

  setup :automation_site

  # The Elixir of `usage-rules.md`, its shop named inside this test.
  defp rules(api) do
    code =
      ~r/```elixir\n(.*?)```/s
      |> Regex.scan(File.read!(@rules), capture: :all_but_first)
      |> Enum.join("\n")
      |> String.replace("MyShop", "MishkaAutomation.APITest.MyShop")
      |> String.replace("MishkaAutomation.API.", api <> ".")
      |> String.replace("MishkaAutomation.API}", api <> "}")
      |> String.replace("MishkaAutomation.API)", api <> ")")

    {modules, said} = with_io(:stderr, fn -> Code.compile_string(code, @rules) end)

    on_exit(fn ->
      for {module, _binary} <- modules do
        :code.purge(module)
        :code.delete(module)
      end
    end)

    {Enum.map(modules, &elem(&1, 0)), said}
  end

  defp refund(ctx, more \\ %{}) do
    API.ask_person(
      Map.merge(
        %{
          site_id: ctx.site.id,
          extension: "my_shop",
          key: "refund:1042",
          title: "Refund order 1042?",
          question: "The buyer asks for $40 back.",
          asks: [@asks]
        },
        more
      )
    )
  end

  defp answer!(card, answer, person),
    do: MishkaAutomation.answer_wait!(card, answer, actor: person, tenant: card.site_id)

  defp clerk!(ctx) do
    create_user_with_permissions!(
      ["admin:dashboard:my_shop:refunds", "admin:dashboard:automation:decision"],
      site_id: ctx.site.id
    )
  end

  describe "the extension of usage-rules.md" do
    test "asks a person, and its hook hears the answer", ctx do
      Process.register(self(), :api_test)
      {[shop, hook], said} = rules("MishkaAutomation.API")
      assert said == ""
      :ok = plug_in("automation:decision:answered", hook, %{extension: :my_shop})

      order = %{id: Ecto.UUID.generate(), number: 1042, total: "$40"}
      assert shop.available?(ctx.site.id)
      assert {:ok, card} = shop.ask_refund(ctx.site.id, order)
      assert card.title == "Refund order 1042?"

      done = answer!(card, %{"answer" => "approved"}, clerk!(ctx))
      assert_received {:refunded, id}
      assert id == order.id
      assert done.then_text == "The extension was told. The refund was sent"

      {:ok, card} = refund(ctx)
      answer!(card, %{"answer" => "rejected", "note" => "Too late."}, ctx.admin)
      refute_received {:refunded, _id}
    end

    test "compiles with no warning and draws no button without Automation", ctx do
      {[shop | _hook], said} = rules("NoAutomationHere.API")
      assert said == ""
      refute shop.available?(ctx.site.id)

      assert shop.ask_refund(ctx.site.id, %{id: "1", number: 1, total: "$1"}) ==
               {:error, :not_available}
    end
  end

  test "every call is not available on a site that switched Automation off", ctx do
    assert API.available?(ctx.site.id)
    {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "Closed for the move")

    refute API.available?(ctx.site.id)
    refute API.available?(nil)
    off = {:error, :not_available}
    id = Ecto.UUID.generate()

    assert API.start_run(ctx.site.id, ctx.admin, id) == off
    assert API.signal(ctx.site.id, "my_shop.order_paid") == off
    assert refund(ctx) == off
    assert API.withdraw(ctx.site.id, "my_shop", "refund:1042") == off
    assert API.save_note(ctx.site.id, ctx.admin, %{title: "A", text: "B"}) == off
    assert API.search_notes(ctx.site.id, ctx.admin, "refund") == off
    assert API.usage(ctx.site.id, ctx.admin) == off
    assert API.ask_model(%{site_id: ctx.site.id, prompt: "Hello"}) == off
  end

  test "starts a run as the person, a master's on the site named, and sends a signal" do
    ctx = live_workflow(%{"type" => "signal", "settings" => %{"name" => "my_shop.order_paid"}})
    master = create_user_with_permissions!(["admin:dashboard:*"])

    for person <- [ctx.admin, master] do
      assert {:ok, run} = API.start_run(ctx.site.id, person, ctx.workflow.id, %{"order" => 1042})
      assert run.site_id == ctx.site.id and run.started_by_id == person.id
      assert run.input["order"] == 1042
    end

    stranger = create_user_with_permissions!(["admin:dashboard:*"], site_id: create_site!().id)
    assert {:error, _refused} = API.start_run(ctx.site.id, stranger, ctx.workflow.id)

    assert API.signal(ctx.site.id, "my_shop.order_paid", %{"order" => 1}, event_id: "paid:1") ==
             {:ok, 1}

    assert API.signal(create_site!().id, "my_shop.order_paid") == {:ok, 0}
  end

  describe "ask_person" do
    test "opens one card for a key, which only who it asks may answer, until it is withdrawn",
         ctx do
      assert {:ok, card} = refund(ctx, %{link: "/admin/dashboard/my-shop/orders/1042"})
      assert {:ok, %{id: same}} = refund(ctx)
      assert same == card.id
      assert {:ok, %{id: other}} = refund(ctx, %{key: "refund:7"})
      assert other != card.id

      nobody =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      assert_raise Ash.Error.Invalid, fn -> answer!(card, %{"answer" => "approved"}, nobody) end

      assert :ok = API.withdraw(ctx.site.id, "my_shop", "refund:1042")
      assert Ash.reload!(card, authorize?: false, tenant: ctx.site.id).state == :cancelled
      assert {:ok, %{id: again}} = refund(ctx, %{why: "The order is older than a month."})
      assert again != card.id
      assert :ok = API.withdraw(ctx.site.id, "my_shop", "refund:1042", "The order was cancelled")

      ended = Ash.get!(Wait, again, authorize?: false, tenant: ctx.site.id)

      assert %{state: :cancelled, decision: %{"why" => "The order is older than a month."}} =
               ended

      assert Card.gone_text(ended) == "The order was cancelled"
    end

    test "with fields brings the typed answer", ctx do
      fields = [%{name: "amount", label: "How much?", type: "integer", required: true}]
      {:ok, card} = refund(ctx, %{fields: fields})
      assert card.decision["kind"] == "question"

      answered = answer!(card, %{"answer" => %{"amount" => 25}}, clerk!(ctx))
      data = %{card: answered, answer: answered.answer}

      assert API.answer("my_shop", data) ==
               {:ok,
                %{key: "refund:1042", answer: :answered, values: %{"amount" => 25}, note: nil}}

      assert API.answer("another", data) == :other
    end

    test "refuses a request that names nobody, another site's link or a field that is not right",
         ctx do
      for {field, wrong} <- [
            asks: %{asks: ["everybody"]},
            asks: %{asks: []},
            link: %{link: "//evil.example/admin"},
            link: %{link: "https://evil.example"},
            title: %{title: " "}
          ] do
        assert {:error, errors} = refund(ctx, wrong)
        assert Enum.any?(errors, &(&1.field == field)), "#{inspect(wrong)}: #{inspect(errors)}"
      end

      assert {:error, _errors} = refund(ctx, %{fields: [%{name: "a b", type: "nothing"}]})
    end
  end

  test "keeps a note in the site's shared memory and finds it again, on that site only", ctx do
    note = %{title: "Refunds", text: "A refund takes 14 days.", tags: ["shop"]}
    assert {:ok, kept} = API.save_note(ctx.site.id, ctx.admin, note)
    assert kept.scope == :site and kept.added_by_id == ctx.admin.id
    MishkaAutomation.Test.Knowledge.index!(kept)

    assert {:ok, %{hits: [hit | _more]}} =
             API.search_notes(ctx.site.id, ctx.admin, "how long does a refund take", limit: 3)

    assert hit.title == "Refunds" and hit.cite.note_id == kept.id

    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert {:ok, %{hits: []}} = API.search_notes(other.id, admin, "refund")
    assert {:error, _refused} = API.search_notes(ctx.site.id, admin, "refund")
  end

  test "reads what the site, a workflow or a person spent, in one query", ctx do
    workflow = Ecto.UUID.generate()
    call = [tokens_in: 100, tokens_out: 20]
    Spend.usage!(ctx.site, [cost: "2", workflow_id: workflow] ++ call)
    Spend.usage!(ctx.site, [cost: "3", person_id: ctx.admin.id] ++ call)
    Spend.usage!(create_site!(), [cost: "9"] ++ call)

    usage = &API.usage(ctx.site.id, ctx.admin, &1)
    assert {{:ok, all}, [_one]} = queries(fn -> usage.([]) end)
    assert Decimal.equal?(all.spent, 5)
    assert %{calls: 2, unpriced_calls: 0, tokens_in: 200, tokens_out: 40} = all

    assert {:ok, %{spent: two, calls: 1}} = usage.(of: {:workflow, workflow}, period: :day)
    assert {:ok, %{spent: three}} = usage.(of: {:person, ctx.admin.id})
    assert Decimal.equal?(two, 2) and Decimal.equal?(three, 3)
    assert {:ok, %{calls: 0, tokens_in: 0}} = usage.(of: {:person, Ecto.UUID.generate()})

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    assert API.usage(ctx.site.id, reader) == {:error, :forbidden}
    assert API.usage(create_site!().id, ctx.admin) == {:error, :forbidden}
  end
end
