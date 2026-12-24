# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.WaitingCardsTest do
  @moduledoc """
  How many questions of an agent may wait for a person at once: so many a key and so many a person,
  each a setting of the site. One more is refused in words, none that waits is dropped, and the
  same call asked twice is one question.
  """
  # Cards go out on the node's events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaAutomation.Test.HubToolCase, only: [people!: 1, call_tool: 3]

  alias MishkaAutomation.Hub.Error
  alias MishkaAutomation.{HubClient, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}

  require Ash.Query

  @tool "automation:project:create"

  setup do
    people = people!(["admin:dashboard:automation:*"])
    {:ok, _} = StandIns.set_tool_policy(people.admin, people.site.id, Tools.of(@tool), :ask)
    people
  end

  defp key(ctx) do
    client =
      HubClient
      |> Ash.Changeset.for_create(
        :issue,
        %{name: "key-#{System.unique_integer([:positive])}", group: "dev"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    caller(ctx.admin, ctx.site.id, group: "all", read_only: false, client_id: client.id)
  end

  defp ask(caller, name), do: call_tool(caller, @tool, %{"input" => %{"name" => name}})

  defp limits!(ctx, key, person) do
    MishkaCmsCore.Settings.put("automation.hub.waiting_per_key", key, site_id: ctx.site.id)
    MishkaCmsCore.Settings.put("automation.hub.waiting_per_person", person, site_id: ctx.site.id)
  end

  defp waiting(ctx) do
    Wait
    |> Ash.Query.filter(state == :open)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "a key's next question is refused in words once its most wait, and none is dropped", ctx do
    limits!(ctx, 2, 50)
    key = key(ctx)
    assert {:asked, first} = ask(key, "One")
    assert {:asked, _second} = ask(key, "Two")

    assert {:refused, {:too_many_waiting, sentence}} = refused = ask(key, "Three")
    assert MishkaCmsCore.Localized.unmark(sentence) =~ "2 questions wait"
    assert %{"errors" => [%{"code" => "too_many_waiting"}]} = Error.of(refused)
    assert length(waiting(ctx)) == 2

    assert {:asked, ^first} = ask(key, "One")
    assert {:asked, _other_key} = ctx |> key() |> ask("Three")

    card = Ash.get!(Wait, first.card, authorize?: false, tenant: ctx.site.id)
    {:ok, _} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
    assert {:asked, _third} = ask(key, "Three")
  end

  test "a person's agents share the person's most", ctx do
    limits!(ctx, 2, 3)

    assert [{:asked, _}, {:asked, _}, {:asked, _}, {:refused, {:too_many_waiting, _}}] =
             for(name <- ~w(One Two Three Four), do: ctx |> key() |> ask(name))
  end

  test "a site that sets none has the shipped ones", ctx do
    assert SiteLimits.hub_waiting(ctx.site.id) == %{key: 20, person: 50}
  end
end
