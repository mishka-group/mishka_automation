# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.TrustedTest do
  @moduledoc """
  A source the site trusts (`MishkaAutomation.Guard.Trusted`): who may say so, what its words may do then, and when trust
  falls by itself.
  """
  # The engine's jobs and the plugin events are every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Localized, only: [unmark: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Connection, Run, Scope, Trigger, TriggerChange}
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.{Said, Trusted}
  alias MishkaAutomation.Memory.Plan
  alias MishkaCmsCore.Settings

  doctest Trusted

  @signed %{"verify" => "hmac_sha256"}

  setup :automation_site
  setup :set_req_test_to_shared

  setup do
    test = self()

    stub_net(fn conn ->
      send(test, {:sent, conn.method, conn.host})
      Req.Test.json(conn, %{"status" => "ok"})
    end)
  end

  defp step(id, settings),
    do: %{"id" => id, "group" => id, "type" => "http", "name" => id, "settings" => settings}

  defp post(text),
    do: step("send", %{"url" => "https://ship.example/new", "method" => "POST", "body" => text})

  defp draft(steps, settings \\ @signed, type \\ "webhook") do
    %{
      "meta" => %{"name" => "Orders"},
      "triggers" => [%{"type" => type, "settings" => settings}],
      "groups" => for(%{"id" => id} <- steps, do: %{"key" => id, "name" => id}),
      "steps" => steps,
      "pipes" =>
        for(
          [%{"id" => from}, %{"id" => to}] <- Enum.chunk_every(steps, 2, 1, :discard),
          do: %{"from" => from, "to" => to}
        )
    }
  end

  defp flow!(ctx, draft) do
    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp webhook(ctx, workflow) do
    Trigger
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.read_one!(opts(ctx))
  end

  defp trust(source, ctx, turn \\ :trust, actor \\ nil),
    do: Scope.update(source, turn, actor || ctx.admin)

  defp trust!(source, ctx) do
    {:ok, trusted} = trust(source, ctx)
    trusted
  end

  defp call!(ctx, workflow) do
    {:ok, _signal} =
      ctx
      |> webhook(workflow)
      |> MishkaAutomation.fire_trigger(%{payload: %{"id" => "7", "note" => "Ring twice"}},
        tenant: ctx.site.id,
        authorize?: false
      )

    drain()
    last_run(ctx, workflow)
  end

  defp last_run(ctx, workflow) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(opts(ctx))
  end

  defp publish!(ctx, workflow, draft) do
    workflow
    |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
    |> Ash.update!()
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp connection!(ctx, attrs \\ %{}) do
    %{name: "ERP", kind: "bearer", base_url: "https://erp.example", secret: "a-made-up-secret"}
    |> Map.merge(attrs)
    |> MishkaAutomation.create_connection!(opts(ctx))
  end

  describe "a signed webhook" do
    test "a call filled with its words runs by its level once the site trusts it", ctx do
      workflow = flow!(ctx, draft([post("{{input.note}}")]))

      assert call!(ctx, workflow).state == :waiting
      refute_received {:sent, _method, _host}

      ctx |> webhook(workflow) |> trust!(ctx)
      run = call!(ctx, workflow)
      assert run.state == :succeeded
      assert_received {:sent, "POST", "ship.example"}

      assert [%{"door" => "webhook", "trusted" => title}] = run.data["touched"]["input"]
      assert Said.started(run.data["touched"]["input"]) =~ title

      {:ok, _untrusted} = ctx |> webhook(workflow) |> trust(ctx, :untrust)
      assert call!(ctx, workflow).state == :waiting
    end

    test "one that checks no signature is never trusted", ctx do
      for verify <- ["none", "address"] do
        webhook = webhook(ctx, flow!(ctx, draft([post("Hi")], %{"verify" => verify})))
        assert {:error, %Ash.Error.Invalid{}} = trust(webhook, ctx)
      end

      by_hand = webhook(ctx, flow!(ctx, draft([post("Hi")], %{}, "manual")))
      assert {:error, %Ash.Error.Invalid{}} = trust(by_hand, ctx)
    end

    test "trust falls when its check is loosened, and stays when the workflow is published as it is",
         ctx do
      signed = draft([post("{{input.note}}")])
      workflow = flow!(ctx, signed)
      ctx |> webhook(workflow) |> trust!(ctx)

      workflow = publish!(ctx, workflow, put_in(signed, ["meta", "name"], "Orders again"))
      assert %{trusted_at: %DateTime{}} = webhook(ctx, workflow)

      workflow =
        publish!(ctx, workflow, draft([post("{{input.note}}")], %{"verify" => "none"}))

      assert %{trusted_at: nil, trusted_by_id: nil} = webhook(ctx, workflow)
      assert call!(ctx, workflow).state == :waiting

      assert [:trusted, :untrusted] =
               TriggerChange
               |> Ash.Query.sort(id: :asc)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.map(& &1.kind)
    end

    test "trust falls when its workflow goes back to an earlier version", ctx do
      signed = draft([post("{{input.note}}")])
      workflow = flow!(ctx, signed)
      first = workflow.live_version_id
      workflow = publish!(ctx, workflow, put_in(signed, ["meta", "name"], "Orders again"))
      ctx |> webhook(workflow) |> trust!(ctx)

      workflow
      |> Ash.Changeset.for_update(:restore, %{version_id: first}, opts(ctx))
      |> Ash.update!()

      assert %{trusted_at: nil} = webhook(ctx, workflow)
    end

    test "one that was removed comes back untrusted", ctx do
      workflow = flow!(ctx, draft([post("Hi")], %{}, "manual"))

      added =
        MishkaAutomation.add_trigger!(
          %{workflow_id: workflow.id, type: "webhook", settings: @signed},
          opts(ctx)
        )

      added |> trust!(ctx) |> Scope.update(:remove, ctx.admin)

      {:ok, back} =
        Trigger |> Ash.get!(added.id, opts(ctx)) |> Scope.update(:bring_back, ctx.admin)

      assert %{removed_at: nil, trusted_at: nil} = back
    end
  end

  describe "a connection" do
    defp read_and_send(settings),
      do:
        draft(
          [
            step("read", Map.merge(%{"connection" => "ERP", "url" => "/orders"}, settings)),
            post("{{steps.read.output.body}}")
          ],
          %{},
          "manual"
        )

    defp start!(ctx, workflow) do
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      MishkaAutomation.get_run!(run.id, opts(ctx))
    end

    test "what it answers counts as the site's own once the site trusts it", ctx do
      connection = connection!(ctx)
      workflow = flow!(ctx, read_and_send(%{}))
      assert start!(ctx, workflow).state == :waiting

      trust!(connection, ctx)
      run = start!(ctx, workflow)
      assert run.state == :succeeded
      assert [%{"door" => "http", "trusted" => "ERP"}] = run.data["steps"]["read"]["touched"]
    end

    test "an answer from another host it was sent on to is a stranger's", ctx do
      stub_net(fn
        %{host: "erp.example"} = conn ->
          conn
          |> Plug.Conn.put_resp_header("location", "https://other.example/orders")
          |> Plug.Conn.send_resp(302, "")

        conn ->
          Req.Test.json(conn, %{"status" => "ok"})
      end)

      ctx |> connection!() |> trust!(ctx)
      run = start!(ctx, flow!(ctx, read_and_send(%{})))

      assert run.state == :waiting
      assert [mark] = run.data["steps"]["read"]["touched"]
      refute is_map_key(mark, "trusted")
    end

    test "trust falls when its address changes, and not when its name does", ctx do
      connection = ctx |> connection!() |> trust!(ctx)
      renamed = MishkaAutomation.update_connection!(connection, %{name: "ERP 2"}, opts(ctx))
      assert %DateTime{} = renamed.trusted_at

      moved =
        MishkaAutomation.update_connection!(
          renamed,
          %{base_url: "https://other.example", secret: "another-made-up-secret"},
          opts(ctx)
        )

      assert %{trusted_at: nil, trusted_by_id: nil} = moved

      assert [:changed, :secret_replaced, :untrusted, :changed, :trusted, :added] |> Enum.sort() ==
               MishkaAutomation.ConnectionChange
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.map(& &1.kind)
               |> Enum.sort()
    end

    test "one that is never sent, or not over https, is not trusted", ctx do
      hook = connection!(ctx, %{name: "Hook", kind: "webhook_secret", base_url: nil})
      assert {:error, %Ash.Error.Invalid{}} = trust(hook, ctx)
      assert {:error, _sentence} = Trusted.may(%Connection{base_url: "http://erp.example"})
    end
  end

  describe "who may say so" do
    setup ctx do
      workflow = flow!(ctx, draft([post("Hi")]))
      %{sources: [connection!(ctx), webhook(ctx, workflow)]}
    end

    test "a person who may change Automation's settings, or a master", ctx do
      builder =
        create_user_with_permissions!(
          ["admin:dashboard:access", "admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      elsewhere =
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )

      for source <- ctx.sources, actor <- [builder, elsewhere] do
        assert {:error, _refused} = trust(source, ctx, :trust, actor)
      end

      master = create_user_with_permissions!(["admin:dashboard:*"])

      for source <- ctx.sources do
        assert {:ok, %{trusted_at: %DateTime{}} = trusted} = trust(source, ctx, :trust, master)
        assert trusted.trusted_by_id == master.id
      end
    end

    test "never an agent and never a run", ctx do
      for source <- ctx.sources,
          turn <- [:trust, :untrust],
          context <- [
            %{shared: %{hub: %{client_id: nil, approved: true}}},
            Origin.put(nil, %{
              workflow_id: Ash.UUID.generate(),
              run_id: Ash.UUID.generate(),
              depth: 0
            })
          ] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 source
                 |> Ash.Changeset.for_update(turn, %{}, [context: context] ++ opts(ctx))
                 |> Ash.update()
      end
    end
  end

  test "a memory workflow that sends on the words of a trusted webhook publishes", ctx do
    {:ok, _on} = Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])
    draft = draft([post("{{input.id}}")])
    workflow = flow!(ctx, draft)

    rules = fn ->
      for %{rule: rule} <-
            Plan.findings(draft, ctx.site.id, level: 4, workflow_id: workflow.id),
          do: rule
    end

    assert "memory_outside_words" in rules.()
    ctx |> webhook(workflow) |> trust!(ctx)
    refute "memory_outside_words" in rules.()
  end

  test "a line says the source by its name" do
    mark = MishkaAutomation.Guard.Words.mark("http", nil, "read", "ERP")
    assert unmark(Said.doors([mark])) == ~s("ERP", a source this site trusts)
  end
end
