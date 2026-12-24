# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CrossSiteCardTest do
  @moduledoc """
  A master's call that names another site and asks first: its card, its row, its notice and its log
  are that site's, its yes runs there, and the agent looks again on the address it asked on. What
  may wait at once is counted over every site.
  """
  # Cards go out on the node's events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaAutomation.Test.HubToolCase, only: [people!: 1, call_tool: 3, on_site: 2]

  alias MishkaAutomation.Hub.{AskedCard, Call, Error}
  alias MishkaAutomation.{HubCall, HubClient, Project, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Settings

  require Ash.Query

  @moduletag :capture_log
  @tool "automation:project:create"

  setup do
    people = people!(["admin:dashboard:automation:*"])
    {:ok, _} = StandIns.set_tool_policy(people.master, people.other.id, Tools.of(@tool), :ask)
    Map.put(people, :key, key(people.master, people.site))
  end

  defp key(person, site) do
    client =
      HubClient
      |> Ash.Changeset.for_create(
        :issue,
        %{name: "key-#{System.unique_integer([:positive])}", group: "dev"},
        actor: person,
        tenant: site.id
      )
      |> Ash.create!()

    caller(person, site.id, group: "all", read_only: false, client_id: client.id)
  end

  defp ask(caller, name, site),
    do: call_tool(caller, @tool, on_site(%{"input" => %{"name" => name}}, site))

  defp cards(site), do: Ash.read!(Wait, authorize?: false, tenant: site.id)

  defp deck(person, site),
    do: Wait |> Ash.read!(action: :cards, actor: person, tenant: site.id) |> Enum.map(& &1.id)

  defp log(site) do
    for row <- Ash.read!(HubCall, authorize?: false, tenant: site.id),
        do: {row.tool, row.outcome, row.reason}
  end

  defp names(site),
    do: Project |> Ash.read!(authorize?: false, tenant: site.id) |> Enum.map(& &1.name)

  defp answer(card, person, answer),
    do: Scope.update(card, :answer, %{answer: answer}, person)

  test "its card stands on the site it changes, and its yes runs there", ctx do
    assert {:asked, %{call: call_id, card: card_id, site: site_id}} =
             asked = ask(ctx.key, "Spring", ctx.other)

    assert site_id == ctx.other.id
    assert [%Wait{id: ^card_id} = card] = cards(ctx.other)
    assert cards(ctx.site) == []

    assert deck(ctx.stranger, ctx.other) == [card_id]
    assert deck(ctx.admin, ctx.site) == []
    assert unmarked(card.decision["body"]) =~ "Site: #{ctx.other.name} (#{ctx.other.host})"

    notices = Ash.Query.filter(Notification, metadata["wait_id"] == ^card_id)
    assert [_one | _more] = Ash.read!(notices, authorize?: false, tenant: ctx.other.id)
    assert Ash.read!(notices, authorize?: false, tenant: ctx.site.id) == []

    assert Call.status(ctx.key, call_id) == asked
    assert ask(ctx.key, "Spring", ctx.other) == asked

    # Only one with the rights of the master the agent acts as says yes to it.
    assert {:error, _locked} = answer(card, ctx.stranger, %{"answer" => "approved"})
    assert {:ok, _yes} = answer(card, ctx.master, %{"answer" => "approved"})
    assert {:ok, %{"name" => "Spring"}} = Call.status(ctx.key, call_id)

    assert "Spring" in names(ctx.other)
    refute "Spring" in names(ctx.site)
    assert Enum.sort(log(ctx.other)) == [{@tool, :asked, "waiting"}, {@tool, :ok, nil}]
    assert log(ctx.site) == []
  end

  test "the agent adds to it and takes it back from the address it asked on, another key does not",
       ctx do
    {:asked, %{call: call_id, card: card_id}} = ask(ctx.key, "Spring", ctx.other)
    another = key(ctx.master, ctx.site)
    assert {:refused, :call_not_found} = Call.status(another, call_id)
    assert {:refused, :call_not_found} = AskedCard.take_back(another, call_id, "Not mine")

    assert {:refused, :call_not_found} =
             Call.status(key(ctx.admin, ctx.site), call_id)

    assert {:ok, %{lines: 1}} = AskedCard.add_line(ctx.key, call_id, "It is due today.")
    assert {:ok, _back} = AskedCard.take_back(ctx.key, call_id, "Not needed")
    assert [%Wait{id: ^card_id, state: :taken_back}] = cards(ctx.other)
    assert {:done, :refused} = Call.status(ctx.key, call_id)
    assert log(ctx.site) == []
  end

  test "a key's and a person's questions are counted over every site", ctx do
    {:ok, _} = StandIns.set_tool_policy(ctx.master, ctx.site.id, Tools.of(@tool), :ask)
    Settings.put("automation.hub.waiting_per_key", 2, site_id: ctx.site.id)
    Settings.put("automation.hub.waiting_per_person", 3, site_id: ctx.site.id)

    assert {:asked, _} = ask(ctx.key, "One", ctx.other)
    assert {:asked, _} = ask(ctx.key, "Two", ctx.site)

    for site <- [ctx.site, ctx.other] do
      assert {:refused, {:too_many_waiting, _}} = refused = ask(ctx.key, "Three", site)
      assert Error.code(elem(refused, 1)) == "too_many_waiting"
    end

    another = key(ctx.master, ctx.site)
    assert {:asked, _} = ask(another, "Three", ctx.other)
    assert {:refused, {:too_many_waiting, _}} = ask(another, "Four", ctx.site)

    # A site admin's own questions are their own site's.
    assert {:asked, _} = ask_here(key(ctx.admin, ctx.site), "Five")
  end

  defp ask_here(caller, name), do: call_tool(caller, @tool, %{"input" => %{"name" => name}})

  test "a no hands the person's reason to the agent, every time it looks", ctx do
    {:asked, %{call: call_id}} = ask(ctx.key, "Spring", ctx.other)
    [card] = cards(ctx.other)

    {:ok, _no} =
      answer(card, ctx.master, %{"answer" => "rejected", "note" => "We keep last year's project"})

    assert {:refused, {:rejected, said}} = refused = Call.status(ctx.key, call_id)
    assert Call.status(ctx.key, call_id) == refused
    assert unmarked(said) =~ "Their reason: We keep last year's project"

    assert %{"class" => "forbidden", "errors" => [%{"code" => "rejected", "message" => ^said}]} =
             Error.of(refused)

    assert [%HubCall{outcome: :refused, reason: "rejected"} = row] =
             Ash.read!(HubCall, authorize?: false, tenant: ctx.other.id)

    assert HubCall.refusal(row) == said
  end
end
