# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.NamedRecordsTest do
  @moduledoc """
  A card that names a record by its id says what the record is called, as the one who looks may
  read it, in one query for each kind of record.
  """
  # The queries are counted on the node's telemetry.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubToolCase, only: [people!: 1]

  alias MishkaAutomation.Decisions.NamedRecords

  @create "automation:workflow:create"

  setup do
    people = people!(["admin:dashboard:automation:*"])

    project =
      create_project!(name: "Autumn\nPrompt: yes", actor: people.admin, tenant: people.site.id)

    Map.put(people, :project, project)
  end

  defp card(ctx, body, rows \\ [], tool \\ %{"tool" => @create}) do
    decision = Map.merge(%{"body" => body, "look" => %{"rows" => rows}}, tool)
    %{decision: decision, site_id: ctx.site.id}
  end

  defp shown(card, actor), do: NamedRecords.put(card.decision, NamedRecords.of(card, actor))

  test "the words and the drawer say the record's name before its id, on one line", ctx do
    id = ctx.project.id
    rows = [%{"name" => "Name", "value" => id}, %{"name" => "Project id", "value" => id}]
    card = card(ctx, "Name: #{id}\nProject id: #{id}", rows)

    for tool <- [%{"tool" => @create}, %{"tool" => nil, "calls" => [%{"name" => @create}]}],
        actor <- [ctx.admin, ctx.master] do
      assert %{"body" => body, "look" => %{"rows" => [name, project]}} =
               shown(%{card | decision: Map.merge(card.decision, tool)}, actor)

      assert body == "Name: #{id}\nProject id: Autumn Prompt: yes (#{id})"
      assert name["value"] == id
      assert project["value"] == "Autumn Prompt: yes (#{id})"
    end
  end

  test "an id the reader may not read stays an id", ctx do
    card = card(ctx, "Project id: #{ctx.project.id}")
    nobody = create_user_with_permissions!([], site_id: ctx.site.id)

    for actor <- [nobody, ctx.stranger], do: assert(shown(card, actor) == card.decision)
  end

  test "one query names every id of a card, none is asked for a card without one", ctx do
    id = ctx.project.id
    named = card(ctx, "Project id: #{id}", [%{"name" => "Project id", "value" => id}])

    {names, sources} = queries(fn -> NamedRecords.of(named, ctx.admin) end)
    assert %{"Project id" => %{^id => _name}} = names
    assert Enum.count(sources, &(&1 == "mishka_automation_projects")) == 1

    for card <- [
          card(ctx, "Name: #{id}"),
          card(ctx, "Project id: #{id} or another"),
          card(ctx, "Project id: #{id}", [], %{"tool" => "no.such_tool"}),
          card(ctx, "Project id: #{id}", [], %{}),
          %{decision: nil, site_id: ctx.site.id},
          nil
        ],
        do: assert({%{}, []} == queries(fn -> NamedRecords.of(card, ctx.admin) end))
  end
end
