# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RecordRulesTest do
  @moduledoc """
  A tool's own rule about some input holds for the record a call changes too
  (`MishkaAutomation.Hub.Rules.OnRecord`): a finished entry's words ask first and so does opening it
  again, a draft's words run alone, and the card belongs to the entry as it showed it.
  """
  # The test's tools are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Call, Rule, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Hub.Rules.OnRecord
  alias MishkaAutomation.{Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools.AsksWhen
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log
  @create "hub_ledger:entry:create"
  @update "hub_ledger:entry:update"
  @final %Rule{tool: @update, cap: :ask, when: %{"status" => ["final"]}}

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*"])

    for {owner, site} <- [{people.admin, people.site}, {people.stranger, people.other}],
        name <- [@create, @update],
        do: {:ok, _} = StandIns.set_tool_policy(owner, site.id, Tools.of(name), :alone)

    Map.merge(people, %{
      draft: entry!(people.site.id, "Draft", "draft"),
      final: entry!(people.site.id, "Books", "final"),
      theirs: entry!(people.other.id, "Theirs", "final")
    })
  end

  defp entry!(site_id, title, status),
    do:
      Entry
      |> Ash.Changeset.for_create(:create, %{title: title, status: status},
        tenant: site_id,
        authorize?: false
      )
      |> Ash.create!()

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: false)
  defp stored(entry), do: Ash.get!(Entry, entry.id, action: :master_read, authorize?: false)
  defp titled(entry, title), do: %{"id" => entry.id, "input" => %{"title" => title}}

  defp cards(ctx),
    do: Ash.read!(Wait, action: :engine_read, authorize?: false, tenant: ctx.site.id)

  # The reads of the ledger's entries while `fun` runs. The ledger is kept in ETS, so Ash's own event
  # of a read is counted.
  defp looks(fun) do
    domain = Ash.Domain.Info.short_name(Ash.Resource.Info.domain(Entry))
    read = [:ash, domain, :read, :start]
    ref = :telemetry_test.attach_event_handlers(self(), [read])
    answer = fun.()
    :telemetry.detach(ref)
    {answer, counted(read, ref, 0)}
  end

  defp counted(read, ref, count) do
    receive do
      {^read, ^ref, _measurements, _metadata} -> counted(read, ref, count + 1)
    after
      0 -> count
    end
  end

  test "a finished entry's words ask first and opening it again asks, a draft's words run alone",
       ctx do
    hub = hub(ctx.admin, ctx.site)

    hub |> call_tool(@update, titled(ctx.draft, "New words")) |> assert_allowed()
    assert stored(ctx.draft).title == "New words"

    for input <- [
          %{"title" => "Other"},
          %{"status" => "open"},
          %{"title" => "X", "status" => nil}
        ] do
      assert {:asked, %{status: "waiting"}} =
               call_tool(hub, @update, %{"id" => ctx.final.id, "input" => input})
    end

    assert %{title: "Books", status: "final"} = stored(ctx.final)
  end

  test "the card says when it asks and what changes, and a yes writes only the entry it showed",
       ctx do
    hub = hub(ctx.admin, ctx.site)
    assert {:asked, %{call: call}} = call_tool(hub, @update, titled(ctx.final, "Ledger"))
    [card] = cards(ctx)

    assert unmarked(card.decision["why"]) =~
             "The extension of this tool asks first for one that is final."

    assert unmarked(card.decision["body"]) =~ "Ledger"
    assert unmarked(card.decision["body"]) =~ "as it is now: Books"

    ctx.final
    |> Ash.Changeset.for_update(:update, %{title: "By hand"},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.update!()

    assert {:error, refused} =
             Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

    assert Exception.message(refused) =~ "read it again"
    assert stored(ctx.final).title == "By hand"

    [now] = cards(ctx)
    {:ok, _} = Scope.update(now, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
    assert {:ok, %{"title" => "Ledger"}} = Call.status(hub, call)
    assert stored(ctx.final).title == "Ledger"
  end

  test "a master's change asks for the entry it finds on any site, by the site it names too",
       ctx do
    hub = hub(ctx.master, ctx.site)

    for args <- [
          titled(ctx.theirs, "Other"),
          Map.put(titled(ctx.theirs, "Other"), "site", ctx.other.id),
          titled(ctx.final, "Other")
        ],
        do: assert({:asked, _waits} = call_tool(hub, @update, args))

    hub |> call_tool(@update, titled(ctx.draft, "By a master")) |> assert_allowed()
    assert stored(ctx.theirs).title == "Theirs"
  end

  test "an entry of another site answers as one that is nowhere, and nobody is asked", ctx do
    hub = hub(ctx.admin, ctx.site)

    said = fn id ->
      assert {:failed, said} =
               call_tool(hub, @update, %{"id" => id, "input" => %{"title" => "Mine"}})

      String.replace(inspect(said), id, "ID")
    end

    assert said.(ctx.theirs.id) == said.(Ecto.UUID.generate())
    assert cards(ctx) == []
    assert stored(ctx.theirs).title == "Theirs"
  end

  test "the entry is read once, and only when the input alone does not say", ctx do
    hub = hub(ctx.admin, ctx.site)
    verdict = fn name, args -> looks(fn -> Call.verdict(hub, name, args) end) end

    assert {{:alone, _tool}, 1} = verdict.(@update, titled(ctx.draft, "Words"))
    assert {{:alone, _tool}, 0} = verdict.(@create, %{"input" => %{"title" => "New"}})

    verdict = Rules.verdict(Rules.of(ctx.site.id), Tools.of(@update), nil)
    record = {ctx.final.id, tenant: ctx.site.id, authorize?: false}

    called = fn verdict, input ->
      looks(fn ->
        Rules.called(verdict, Tools.of(@update), input, nil, [ctx.site.id], record).cap
      end)
    end

    assert {:ask, 1} = called.(verdict, %{"title" => "Words"})
    assert {:ask, 0} = called.(verdict, %{"status" => "final"})
    assert {:ask, 0} = called.(%{verdict | cap: :ask}, %{"title" => "Words"})
    assert {:never, 0} = called.(%{verdict | cap: :never}, %{"title" => "Words"})
  end

  test "a record nobody could read asks, one that is not there or no id does not", ctx do
    holds? = &OnRecord.holds?(@final, Tools.of(@update), &1)
    as = [tenant: ctx.site.id, authorize?: false]

    assert holds?.({ctx.final.id, as})
    refute holds?.({ctx.draft.id, as})
    refute holds?.({ctx.theirs.id, as})
    refute holds?.({Ecto.UUID.generate(), as})
    refute holds?.({"not-a-uuid", as})
    refute holds?.({nil, as})

    # With no site the read itself fails.
    assert holds?.({ctx.draft.id, authorize?: false})
  end

  test "a dry run and the pages say when it asks", ctx do
    hub = hub(ctx.admin, ctx.site)

    assert {:ok, %{"rule" => %{"cap" => "ask", "when" => %{"status" => ["final"]}}}} =
             Call.dry_run(hub, @update, titled(ctx.final, "Other"))

    assert {:ok, %{"rule" => %{"cap" => "alone"}}} =
             Call.dry_run(hub, @update, titled(ctx.draft, "Other"))

    tool = Enum.find(MishkaAutomation.Hub.Catalog.tools(), &(&1.name == @update))
    assert unmarked(AsksWhen.text(tool)) == "Asks first for one that is final"
    assert AsksWhen.text(Tools.of(@create)) == nil

    %{change: listed} = Agent.of(ctx.site.id, [tool])
    assert [%{asks?: false, asks_when: "" <> _said}] = listed

    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@update), :ask)
    assert %{change: [%{asks?: true, asks_when: nil}]} = Agent.of(ctx.site.id, [tool])
  end

  test "the words name one value, several, and an input that is no state" do
    text = &unmarked(AsksWhen.text(%{rule: &1, rule_when: &2}))

    assert text.(:ask, %{status: ["published", "scheduled"]}) ==
             "Asks first for one that is published or scheduled"

    assert text.(:ask, %{active: [true]}) == "Asks first for one that is active"
    assert text.(:ask, %{active: [false]}) == "Asks first when active is false"
    assert text.(:ask, %{sandbox: [false]}) == "Asks first when sandbox is false"
    assert text.(:person, %{"status" => ["closed"]}) == "Only a person when status is closed"
    assert text.(:never, %{"kind_of" => ["a", "b"]}) == "Never when kind of is a or b"
    assert AsksWhen.text(%{rule: :ask, rule_when: nil}) == nil
  end
end
