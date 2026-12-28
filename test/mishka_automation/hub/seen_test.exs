# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SeenTest do
  @moduledoc """
  A yes belongs to the record as the card showed it (ADR 0061): it runs once, on that record, within
  the hours the site gives it.
  """
  # Cards go out on the node's events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaAutomation.Test.HubToolCase, only: [people!: 1, call_tool: 3]

  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Hub.{Call, Seen}
  alias MishkaAutomation.{HubCall, Project, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns

  @moduletag :capture_log
  @project "automation:project:update"
  @page "runtime:page:update"
  @remove "runtime:page:destroy"
  @archive "automation:workflow:archive"
  @unarchive "automation:workflow:unarchive"

  setup do
    people = people!(["admin:dashboard:automation:*", "admin:dashboard:runtime:page"])
    project = create_project!(name: "Shop", actor: people.admin, tenant: people.site.id)
    Map.put(people, :project, project)
  end

  defp agent(ctx, user \\ nil),
    do: caller(user || ctx.admin, ctx.site.id, group: "all", read_only: false)

  defp ask!(ctx, name, args, user \\ nil) do
    {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), :ask)
    assert {:asked, %{call: call, card: card}} = ctx |> agent(user) |> call_tool(name, args)
    {call, Ash.get!(Wait, card, authorize?: false, tenant: ctx.site.id)}
  end

  defp yes!(card, user), do: {:ok, _} = answer(card, user)

  defp answer(card, user),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, user)

  defp text(card), do: MishkaCmsCore.Localized.unmark(card.decision["body"])

  defp approved!(ctx, name, args) do
    {call, card} = ask!(ctx, name, args)
    yes!(card, ctx.admin)
    call
  end

  defp renames(ctx, name \\ "Store"),
    do: %{"id" => ctx.project.id, "input" => %{"name" => name}}

  defp name_of(ctx),
    do: Ash.get!(Project, ctx.project.id, authorize?: false, tenant: ctx.site.id).name

  defp by_hand!(ctx, name) do
    Project
    |> Ash.get!(ctx.project.id, authorize?: false, tenant: ctx.site.id)
    |> Scope.update(:update, %{name: name}, ctx.admin)
  end

  test "a yes runs on the record the card showed", ctx do
    call = approved!(ctx, @project, renames(ctx))

    assert {:ok, %{"name" => "Store"}} = Call.status(agent(ctx), call)
    assert name_of(ctx) == "Store"
  end

  test "a record changed since the card opened is left alone: the agent reads what changed and may ask again",
       ctx do
    call = approved!(ctx, @project, renames(ctx))
    {:ok, _} = by_hand!(ctx, "Market")

    assert {:refused, {:changed, sentence}} = Call.status(agent(ctx), call)
    assert sentence =~ "name"
    refute sentence =~ "Market"
    assert name_of(ctx) == "Market"

    assert %{outcome: :refused, reason: "changed", pending: nil} =
             Ash.get!(HubCall, call, authorize?: false, tenant: ctx.site.id)

    assert {:done, :refused} = Call.status(agent(ctx), call)
    again = approved!(ctx, @project, renames(ctx))
    refute again == call
    assert {:ok, %{"name" => "Store"}} = Call.status(agent(ctx), again)
  end

  test "of two cards on one record the second yes writes nothing over the first", ctx do
    {older, older_card} = ask!(ctx, @project, renames(ctx, "Older"))
    {newer, newer_card} = ask!(ctx, @project, renames(ctx, "Newer"))
    yes!(newer_card, ctx.admin)
    yes!(older_card, ctx.admin)

    assert {:ok, %{"name" => "Newer"}} = Call.status(agent(ctx), newer)
    assert {:refused, {:changed, _sentence}} = Call.status(agent(ctx), older)
    assert name_of(ctx) == "Newer"
  end

  test "a yes to a card whose record changed answers nothing: the card shows the values of now, and the next yes writes",
       ctx do
    {newer, newer_card} = ask!(ctx, @project, renames(ctx, "Newer"))
    {older, older_card} = ask!(ctx, @project, renames(ctx, "Older"))
    assert text(older_card) =~ "as it is now: Shop"
    assert unmarked(older_card.title) =~ "Shop"

    yes!(newer_card, ctx.admin)
    assert {:ok, %{"name" => "Newer"}} = Call.status(agent(ctx), newer)

    for user <- [ctx.admin, ctx.master] do
      assert {:error, refused} = answer(older_card, user)
      assert Exception.message(refused) =~ "read it again"
    end

    assert {:asked, _still} = Call.status(agent(ctx), older)
    now = Ash.get!(Wait, older_card.id, authorize?: false, tenant: ctx.site.id)
    assert now.state == :open
    assert now.decision["since"] =~ "Changed since this was asked: name"
    assert text(now) =~ "as it is now: Newer"
    refute text(now) =~ "Shop"
    assert unmarked(now.title) =~ ~r/Newer.*Older/
    assert now.decision["title"] == now.title
    refute unmarked(now.title) =~ "Shop"
    assert name_of(ctx) == "Newer"

    yes!(now, ctx.admin)
    assert {:ok, %{"name" => "Older"}} = Call.status(agent(ctx), older)
    assert name_of(ctx) == "Older"
  end

  test "a card whose record lost its name is drawn again too, with what the record is called read on the call's site",
       ctx do
    for {user, admin, site, on} <- [
          {ctx.admin, ctx.admin, ctx.site, %{}},
          {ctx.master, ctx.stranger, ctx.other, %{"site" => ctx.other.id}}
        ] do
      as = [actor: admin, tenant: site.id]
      project = create_project!(as)
      workflow = create_workflow!([name: "Orders", project_id: project.id] ++ as)
      {:ok, _} = StandIns.set_tool_policy(ctx.master, site.id, Tools.of(@archive), :ask)
      args = Map.put(on, "id", workflow.id)

      assert {:asked, %{call: call, card: id}} = ctx |> agent(user) |> call_tool(@archive, args)
      card = Ash.get!(Wait, id, action: :engine_read, authorize?: false)
      assert %{"title" => "Orders"} = card.decision["about"]

      Ecto.Adapters.SQL.query!(
        MishkaAutomation.Repo,
        "UPDATE mishka_automation_workflows SET name = '' WHERE id = $1",
        [Ecto.UUID.dump!(workflow.id)]
      )

      assert {:error, refused} = answer(card, user)
      assert Exception.message(refused) =~ "read it again"
      now = Ash.get!(Wait, id, action: :engine_read, authorize?: false)
      assert %{"id" => id, "title" => ""} = now.decision["about"]
      assert id == workflow.id

      yes!(now, user)
      assert {:ok, _archived} = Call.status(agent(ctx, user), call)
    end
  end

  test "a workflow an agent archived after a yes comes back with its unarchive, for a site's admin and a master",
       ctx do
    as = [actor: ctx.admin, tenant: ctx.site.id]

    for user <- [ctx.admin, ctx.master] do
      %{id: id} = create_workflow!([name: "Orders", project_id: ctx.project.id] ++ as)

      # What would happen is said as the change it is: the row stays.
      assert {:ok, %{"would" => "update", "record" => ^id, "changes" => %{"state" => state}}} =
               Call.dry_run(agent(ctx, user), @archive, %{"id" => id})

      assert state == %{"from" => "draft", "to" => "archived"}

      for {name, state, listed?} <- [{@archive, :archived, false}, {@unarchive, :draft, true}] do
        {call, card} = ask!(ctx, name, %{"id" => id}, user)
        yes!(card, user)

        assert {:ok, %{"id" => ^id}} = Call.status(agent(ctx, user), call)
        assert %{state: ^state} = MishkaAutomation.get_workflow!(id, as)

        assert {:ok, %{"records" => listed}} =
                 ctx |> agent(user) |> call_tool("automation:workflow:list", %{})

        assert Enum.any?(listed, &(&1["id"] == id)) == listed?
      end
    end
  end

  test "a no needs no second look, and a record as the card shows it none either", ctx do
    {_call, card} = ask!(ctx, @project, renames(ctx))
    {:ok, _} = by_hand!(ctx, "Market")

    assert {:ok, %{state: :answered}} =
             Scope.update(
               card,
               :answer,
               %{answer: %{"answer" => "rejected", "note" => "No"}},
               ctx.admin
             )
  end

  test "a change of what the call does not write counts too, for a master as well", ctx do
    page = create_page!(site_id: ctx.site.id, name: "Home", template: "<p>One</p>")
    args = %{"id" => page.id, "input" => %{"name" => "Start"}}
    {call, card} = ask!(ctx, @page, args, ctx.master)
    yes!(card, ctx.master)

    page
    |> Ash.Changeset.for_update(:update, %{template: "<p>Two</p>"},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert {:refused, {:changed, sentence}} = Call.status(agent(ctx, ctx.master), call)
    assert sentence =~ "template"
  end

  test "a change that lands between the look and the write is met by the write itself", ctx do
    call = approved!(ctx, @project, renames(ctx))
    test = self()
    looks = :counters.new(1, [])
    id = {__MODULE__, test}

    # The second read of the project is the write's own look; the change lands right after it.
    :telemetry.attach(
      id,
      [:ash, :mishka_automation, :read, :stop],
      fn _event, _measures, %{resource_short_name: name}, _config ->
        if self() == test and name == :project do
          :counters.add(looks, 1, 1)
          if :counters.get(looks, 1) == 2, do: {:ok, _} = by_hand!(ctx, "Market")
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    assert {:failed, _text} = answer = Call.status(agent(ctx), call)

    assert %{"errors" => [%{"code" => "forbidden", "message" => said}]} =
             MishkaAutomation.Hub.Error.of(answer)

    assert said =~ "name"
    assert name_of(ctx) == "Market"
  end

  test "a removal takes only the record that was shown", ctx do
    kept = create_page!(site_id: ctx.site.id, name: "kept", template: "<p>One</p>")
    gone = create_page!(site_id: ctx.site.id, name: "gone", template: "<p>One</p>")

    [kept_call, gone_call] =
      for page <- [kept, gone], do: approved!(ctx, @remove, %{"id" => page.id})

    kept
    |> Ash.Changeset.for_update(:update, %{template: "<p>Two</p>"},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert {:refused, {:changed, _sentence}} = Call.status(agent(ctx), kept_call)
    assert {:ok, %{"name" => "gone"}} = Call.status(agent(ctx), gone_call)

    pages = Ash.read!(MishkaCmsCore.Runtime.Page, authorize?: false, tenant: ctx.site.id)
    assert Enum.map(pages, & &1.name) == ["kept"]
  end

  test "a yes runs once, whoever looks at the same time", ctx do
    call = approved!(ctx, "automation:project:create", %{"input" => %{"name" => "Only one"}})
    looks = for _look <- 1..6, do: Task.async(fn -> Call.status(agent(ctx), call) end)
    answers = Task.await_many(looks)

    assert [{:ok, %{"name" => "Only one"}}] = Enum.filter(answers, &match?({:ok, _answer}, &1))

    projects = Ash.read!(Project, authorize?: false, tenant: ctx.site.id)
    assert Enum.count(projects, &(&1.name == "Only one")) == 1
  end

  test "a yes lasts the hours of its site, a day when it sets none", ctx do
    aged = fn hours ->
      {call, card} = ask!(ctx, @project, renames(ctx))
      yes!(card, ctx.admin)
      at = DateTime.add(DateTime.utc_now(), -hours * 3600 - 60, :second)

      Ecto.Adapters.SQL.query!(
        MishkaAutomation.Repo,
        "UPDATE mishka_automation_waits SET answered_at = $1 WHERE id = $2",
        [at, Ecto.UUID.dump!(card.id)]
      )

      call
    end

    assert {:refused, {:lapsed, sentence}} = Call.status(agent(ctx), aged.(24))
    assert sentence =~ "24"
    assert name_of(ctx) == "Shop"

    MishkaCmsCore.Settings.put(Settings.keys().yes_lasts, 72, site_id: ctx.site.id)
    assert {:ok, %{"name" => "Store"}} = Call.status(agent(ctx), aged.(24))
  end

  test "every field that moves by itself is a field of its resource" do
    for {resource, names} <- Seen.moving(), is_list(names), name <- names do
      assert Ash.Resource.Info.attribute(resource, name), "#{inspect(resource)} has no #{name}"
    end
  end

  test "a record that works by itself is held to its name and to what the call writes" do
    run = struct(MishkaAutomation.Run, state: :running, steps_done: 1, note: "a")
    seen = Seen.of(run, ["note"])

    assert Seen.changed(seen, %{run | steps_done: 2}) == []
  end
end
