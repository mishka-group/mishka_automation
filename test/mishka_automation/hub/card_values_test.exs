# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CardValuesTest do
  @moduledoc """
  The card of a hub call says every value a yes lets through: each input as it will be saved, the
  one the record holds now beside it, the record by its name, a long text whole behind the card's
  button, and no secret.
  """
  # The test's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaAutomation.Test.HubToolCase, only: [people!: 1, call_tool: 3, on_site: 2]

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.{Tools, Wait}
  alias MishkaCmsCore.Agent.Actions

  @moduletag :capture_log
  @create "hub_ledger:entry:create"
  @update "hub_ledger:entry:update"
  @page "runtime:page:update"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*", "admin:dashboard:runtime:page"])
    Map.put(people, :entry, entry!(people.site.id, "The old title"))
  end

  defp entry!(site_id, title),
    do:
      Entry
      |> Ash.Changeset.for_create(:create, %{title: title}, tenant: site_id, authorize?: false)
      |> Ash.create!()

  defp asks!(ctx, names),
    do:
      Enum.each(names, fn name ->
        {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), :ask)
      end)

  defp ask!(user, site, name, args, acts_on \\ nil) do
    caller = caller(user, site.id, group: "all", read_only: false)
    assert {:asked, %{card: card_id}} = call_tool(caller, name, args)
    Ash.get!(Wait, card_id, authorize?: false, tenant: (acts_on || site).id)
  end

  defp lines(card), do: card.decision["body"] |> unmarked() |> String.split("\n")

  defp rows(card),
    do: for(row <- card.decision["look"]["rows"], do: {unmarked(row["name"]), row["value"]})

  test "a change says the record by its name, and each new value beside the one it has now",
       ctx do
    asks!(ctx, [@update])
    args = %{"id" => ctx.entry.id, "input" => %{"title" => "The new title", "status" => "draft"}}

    for user <- [ctx.admin, ctx.master] do
      card = ask!(user, ctx.site, @update, args)

      assert Enum.take(lines(card), 3) == [
               "Record: The old title",
               "Title: The new title",
               "Title, as it is now: The old title"
             ]

      assert "Status: draft" in lines(card)
      assert "Id: #{ctx.entry.id}" in lines(card)
      assert unmarked(card.title) =~ "“The old title”"
      assert card.decision["about"]["title"] == "The old title"
      refute "Site id" in Enum.map(rows(card), &elem(&1, 0))
    end
  end

  test "a master's call on another site says the site and that site's record", ctx do
    theirs = entry!(ctx.other.id, "Of the other site")
    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@update), :ask)
    args = on_site(%{"id" => theirs.id, "input" => %{"title" => "New"}}, ctx.other)
    card = ask!(ctx.master, ctx.site, @update, args, ctx.other)

    assert "Record: Of the other site" in lines(card)
    assert "Site: #{ctx.other.name} (#{ctx.other.host})" in lines(card)
  end

  test "what the action sets by itself is said too, and no secret in any place", ctx do
    asks!(ctx, [@create])
    input = %{"title" => "Kept", "secret" => "s3cr3t-value"}
    card = ask!(ctx.admin, ctx.site, @create, %{"input" => input})

    assert "Title: Kept" in lines(card)
    assert "Made by: site" in lines(card)
    assert "Secret: [hidden]" in lines(card)
    refute JSON.encode!(card.decision) =~ "s3cr3t-value"
  end

  test "a long text is cut on the card, says so, and is whole behind its button", ctx do
    asks!(ctx, [@page])
    old = "<div>" <> String.duplicate("<p>Old words</p>", 100) <> "</div>"
    new = "<div>" <> String.duplicate("<p>New words</p>\n", 3_000) <> "</div>"
    page = create_page!(site_id: ctx.site.id, name: "Home", template: old)
    card = ask!(ctx.admin, ctx.site, @page, %{"id" => page.id, "input" => %{"template" => new}})

    assert Enum.any?(
             lines(card),
             &(&1 =~ "Template: <div>" and &1 =~ "more letters in \"What it hands the tool\"")
           )

    assert {"Record", page.name} in rows(card)
    assert {"Template", new} in rows(card)
    assert {"Template, as it is now", old} in rows(card)
    refute Map.has_key?(card.decision["look"], "text")
  end

  test "a call that names a workflow by its id says the workflow's name", ctx do
    project = create_project!(name: "Shop", actor: ctx.admin, tenant: ctx.site.id)

    workflow =
      published_workflow!(
        name: "Weekly digest",
        project_id: project.id,
        draft: trigger_draft(%{"type" => "manual"}),
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    asks!(ctx, ["runs.start", "automation:workflow:archive"])

    {:ok, _zone} =
      MishkaCmsCore.Settings.put("automation.triggers.timezone", "Asia/Tokyo",
        site_id: ctx.site.id
      )

    on_exit(fn ->
      MishkaCmsCore.Settings.put("automation.triggers.timezone", nil, site_id: ctx.site.id)
    end)

    start = ask!(ctx.admin, ctx.site, "runs.start", %{"input" => %{"workflow_id" => workflow.id}})
    assert "Workflow id: Weekly digest (#{workflow.id})" in lines(start)

    archive = ask!(ctx.admin, ctx.site, "automation:workflow:archive", %{"id" => workflow.id})
    assert "Record: Weekly digest" in lines(archive)
    assert unmarked(archive.title) =~ "the workflow “Weekly digest”"
    assert archive.decision["about"]["link"] =~ workflow.id

    # A moment reads as the site's people read one, on the card and behind its button.
    moment = ~r/^\d{1,2} \w{3} \d{4}, \d\d:\d\d \(Asia\/Tokyo\)$/
    {_name, at} = Enum.find(rows(archive), &(elem(&1, 0) == "Archived at"))
    assert at =~ moment
    assert "Archived at: #{at}" in lines(archive)
  end

  test "a change far down a long text shows the part that differs, on both lines", ctx do
    asks!(ctx, [@page])
    same = String.duplicate("<p>Same words</p>", 60)

    page =
      create_page!(site_id: ctx.site.id, name: "Home", template: same <> "<b>Old</b>" <> same)

    input = %{"template" => same <> "<b>New</b>" <> same}
    card = ask!(ctx.admin, ctx.site, @page, %{"id" => page.id, "input" => input})

    [new, now] = Enum.filter(lines(card), &String.starts_with?(&1, "Template"))
    assert new =~ "<b>New</b>"
    assert now =~ "Template, as it is now: "
    assert now =~ "<b>Old</b>"
  end

  test "a new workflow is said as a person reads it: its start, its steps, its tools, its problems",
       ctx do
    name = "automation:workflow:create"
    asks!(ctx, [name])

    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "read",
          "name" => "Read the page",
          "type" => "cms.tool_call",
          "group" => "main",
          "settings" => %{"tool" => "runtime:page:read"}
        }
      ]
    }

    card = ask!(ctx.admin, ctx.site, name, %{"input" => %{"name" => "Digest", "draft" => draft}})
    said = lines(card)

    assert "Name: Digest" in said
    assert Enum.any?(said, &String.starts_with?(&1, "Starts: "))
    assert Enum.any?(said, &(&1 =~ "Steps: Read the page ("))
    assert "Tools it uses: runtime:page:read" in said
    text = JSON.encode!(card.decision["body"]) <> JSON.encode!(card.decision["look"])
    refute text =~ "Draft"
    refute text =~ "Created by"
    refute text =~ "Owner id"
    refute text =~ ctx.admin.id
  end
end
