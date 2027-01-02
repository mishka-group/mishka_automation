# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.LimitsDoorsTest do
  @moduledoc """
  The limits on words from outside (#392) at the doors themselves: what a webhook answers over a limit, for a workflow kept, in
  memory and gathering, a visitor's comment and an anonymous form, and a model that is never called past one.
  """
  # serve_localhost!/1 caches the master site for the whole node, and so are the counts.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Guard.Limits
  alias MishkaAutomation.{Memory, Run, Scope, Signal}
  alias MishkaAutomation.Triggers.Events
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Settings

  setup :serve_localhost!

  defp flow(ctx, draft_limits \\ %{}) do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    name = "Doors #{System.unique_integer([:positive])}"
    project = create_project!(name: name, actor: admin, tenant: ctx.site.id)

    draft = %{
      "meta" => %{"name" => "Doors"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "G"}],
      "steps" => [
        %{
          "id" => "log",
          "group" => "g",
          "name" => "Log",
          "type" => "flow.log",
          "settings" => %{"message" => "{{input.text}}"}
        }
      ],
      "limits" => draft_limits
    }

    workflow =
      published_workflow!(
        name: "Doors",
        project_id: project.id,
        draft: draft,
        actor: admin,
        tenant: ctx.site.id
      )

    Map.merge(ctx, %{admin: admin, workflow: workflow})
  end

  defp trigger!(ctx, type, settings, limits) do
    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: type, settings: settings},
        opts(ctx)
      )

    {:ok, limited} = Scope.update(trigger, :set_limits, %{limits: limits}, ctx.admin)
    Map.merge(ctx, %{trigger: limited, secret: trigger.__metadata__[:secret]})
  end

  defp call(ctx, who, text) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> post(
      "/webhooks/automation/#{ctx.trigger.id}/#{ctx.secret}",
      JSON.encode!(%{"from" => who, "text" => text})
    )
  end

  defp all(ctx, resource), do: Ash.read!(resource, tenant: ctx.site.id, authorize?: false)

  defp limited!(conn) do
    assert %{"error" => "limited", "note" => note} = json_response(conn, 429)
    assert [seconds] = get_resp_header(conn, "retry-after")
    assert String.to_integer(seconds) in 1..90_000
    note
  end

  @open %{"verify" => "address"}
  @own %{"writer_in" => "from", "writer_day" => "1"}

  test "a webhook says 429 and when to come again, and another writer still gets in", ctx do
    ctx = ctx |> flow() |> trigger!("webhook", @open, @own)
    assert json_response(call(ctx, "nina", "hello there"), 202)["result"] == "started"
    assert ctx |> call("nina", "and again") |> limited!() =~ "Try again tomorrow"
    assert json_response(call(ctx, "ben", "hello there"), 202)["result"] == "started"
    assert length(all(ctx, Run)) == 2
  end

  test "one over the door's number is taken and waits", ctx do
    ctx = ctx |> flow() |> trigger!("webhook", @open, %{"door_day" => "1"})
    assert json_response(call(ctx, "a", "hello there"), 202)["result"] == "started"
    assert json_response(call(ctx, "b", "me too"), 202)["result"] == "queued"
    limited!(call(ctx, "c", "and me"))
  end

  test "one that waits for its answer is refused, since a person may take a day", ctx do
    ctx =
      ctx
      |> flow()
      |> trigger!("webhook", Map.put(@open, "respond", "output"), %{"door_day" => "1"})

    call(ctx, "a", "hello there")
    limited!(call(ctx, "b", "me too"))
    assert length(all(ctx, Run)) == 1
  end

  test "a webhook that gathers keeps nothing of one over a limit", ctx do
    ctx = ctx |> flow() |> trigger!("webhook", Map.put(@open, "gather", true), @own)
    assert json_response(call(ctx, "nina", "hello there"), 202)["result"] == "gathered"
    limited!(call(ctx, "nina", "and again"))
    assert length(all(ctx, MishkaAutomation.GatheredEvent)) == 1
  end

  test "a workflow in memory refuses over either limit, and may run again tomorrow", ctx do
    {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])

    ctx =
      ctx |> flow(%{"run_mode" => "memory"}) |> trigger!("webhook", @open, %{"door_day" => "1"})

    assert json_response(call(ctx, "a", "hello there"), 202)["result"] == "started"
    limited!(call(ctx, "b", "me too"))
    assert all(ctx, Signal) == []
  end

  describe "a CMS event" do
    @comment "blog:comment:after_create"

    defp comment(ctx, person, text) do
      Events.heard(@comment, %{"id" => Ash.UUID.generate(), "body" => text}, %{
        site_id: ctx.site.id,
        actor: person
      })

      drain()
    end

    defp visitor(ctx), do: create_user!(site_id: ctx.site.id)

    test "counts a signed-in visitor by their account", ctx do
      ctx = ctx |> flow() |> trigger!("event", %{"event" => @comment}, %{"writer_day" => "1"})
      [nina, ben] = [visitor(ctx), visitor(ctx)]

      for {who, text} <- [{nina, "first one"}, {nina, "second one"}, {ben, "first one"}],
          do: comment(ctx, who, text)

      assert length(all(ctx, Run)) == 2

      {:ok, _known} =
        Scope.create(
          MishkaAutomation.GuardWriter,
          :add,
          %{trigger_id: ctx.trigger.id, user_id: nina.id},
          ctx.admin,
          ctx.site.id
        )

      comment(ctx, nina, "third one")
      comment(ctx, ben, "second one")
      assert length(all(ctx, Run)) == 3
    end

    test "nobody is a writer when nobody signed in: the door's number holds", ctx do
      ctx = ctx |> flow() |> trigger!("event", %{"event" => @comment}, %{"door_day" => "1"})
      for text <- ["first one", "second one"], do: comment(ctx, nil, text)

      assert all(ctx, Run) |> Enum.map(&{&1.state == :held, &1.held_writer}) |> Enum.sort() ==
               [{false, nil}, {true, nil}]
    end

    test "staff are not counted", ctx do
      ctx = ctx |> flow() |> trigger!("event", %{"event" => @comment}, %{"door_day" => "1"})
      for n <- 1..3, do: comment(ctx, ctx.admin, "number #{n}")
      refute Enum.any?(all(ctx, Run), &(&1.state == :held))
    end
  end

  test "a visitor's hash names nobody", ctx do
    person = %User{id: Ash.UUID.generate(), confirmed_at: DateTime.utc_now()}
    assert %{"hash" => hash, "since" => "" <> _} = Limits.visitor(ctx.site.id, %{actor: person})
    refute hash == person.id
    assert Limits.visitor(ctx.site.id, %{actor: nil}) == nil
    assert Limits.visitor(nil, %{actor: person}) == nil
  end
end
