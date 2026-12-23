# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.OwnAddressTest do
  @moduledoc """
  A call to the site's own address (#147): a "Call a web address" step sends its run's origin in a
  signed header only to the site's own host, the webhook trusts it only when its signature checks
  out for that site and carries the chain on (one deeper, the same workflow skipped, too deep
  skipped), a forged, old or other site's header is ignored, and the Audit warns about the step.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Signal
  alias MishkaAutomation.StepType.{Http, Net}
  alias MishkaAutomation.Workflow.{Definition, Draft}

  setup :serve_localhost!

  setup %{site: site} do
    ctx = live_workflow(%{"type" => "manual"}, site: site)

    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "address"}},
        actor: ctx.admin,
        tenant: site.id
      )

    Map.merge(ctx, %{trigger: trigger, secret: trigger.__metadata__.secret})
  end

  defp origin(workflow_id, depth),
    do: %{workflow_id: workflow_id, run_id: Ash.UUID.generate(), depth: depth}

  defp call(ctx, header) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> then(&if(header, do: put_req_header(&1, Origin.header(), header), else: &1))
    |> post("/webhooks/automation/#{ctx.trigger.id}/#{ctx.secret}", "{}")
  end

  defp depths(ctx) do
    ctx
    |> runs()
    |> Enum.map(& &1.signal_depth)
  end

  defp runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  defp notes(ctx),
    do:
      Signal
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(&{&1.outcome, &1.note})

  describe "the webhook" do
    test "a header signed for this site starts the run one deeper in its chain", ctx do
      header = Origin.sign(origin(Ash.UUID.generate(), 1), ctx.site.id)

      assert %{"result" => "started"} = json_response(call(ctx, header), 202)
      assert depths(ctx) == [2]
    end

    test "a forged, old or other site's header is ignored: the call starts a new chain", ctx do
      good = Origin.sign(origin(Ash.UUID.generate(), 2), ctx.site.id)
      forged = String.slice(good, 0..-3//1) <> "xx"
      other_site = Origin.sign(origin(Ash.UUID.generate(), 2), Ash.UUID.generate())

      old =
        Phoenix.Token.sign(
          Application.fetch_env!(:mishka_cms_core, :endpoint),
          "mishka automation origin " <> ctx.site.id,
          %{"workflow_id" => ctx.workflow.id, "run_id" => Ash.UUID.generate(), "depth" => 2},
          signed_at: System.system_time(:second) - 600
        )

      for header <- [forged, other_site, old, "not a token"],
          do: assert(%{"result" => "started"} = json_response(call(ctx, header), 202))

      assert Origin.verify(forged, ctx.site.id) == nil
      assert depths(ctx) |> Enum.map(&(&1 || 0)) |> Enum.uniq() == [0]
      assert length(runs(ctx)) == 4
    end

    test "a call from a run of this same workflow does not start it again", ctx do
      header = Origin.sign(origin(ctx.workflow.id, 0), ctx.site.id)

      assert %{"result" => "skipped", "note" => note} = json_response(call(ctx, header), 200)
      assert note == Origin.same_workflow_note()
      assert runs(ctx) == []
    end

    test "a chain deeper than the site allows starts nothing, stored as skipped", ctx do
      ref = make_ref()
      test = self()

      :telemetry.attach(
        ref,
        Origin.stopped_event(),
        fn _event, _measures, meta, _config -> send(test, {:stopped, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(ref) end)

      header = Origin.sign(origin(Ash.UUID.generate(), Origin.limit(ctx.site.id)), ctx.site.id)

      assert %{"result" => "skipped"} = json_response(call(ctx, header), 200)
      assert runs(ctx) == []
      assert [{:skipped, note}] = notes(ctx)
      assert note == Origin.too_deep_note()
      assert_received {:stopped, %{reason: :too_deep, workflow_id: workflow_id}}
      assert workflow_id == ctx.workflow.id
    end
  end

  describe "the Call a web address step" do
    # A site's host may not be an address, so this one is only in the core's site cache, where
    # the step reads its own host: the address check lets a public address through.
    setup ctx do
      id = Ash.UUID.generate()
      site = %{id: id, name: "public " <> id, host: "93.184.215.14", priority: 1, active: true}
      :ok = MishkaCmsCore.Runtime.States.SiteState.save(site)
      on_exit(fn -> MishkaCmsCore.Runtime.States.SiteState.delete(id) end)
      Map.put(ctx, :public_site, site)
    end

    defp sent_header(url, context) do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, {:origin, Plug.Conn.get_req_header(conn, Origin.header())})
        Req.Test.json(conn, %{})
      end)

      {:ok, settings} = Http.Settings.builder(%{"url" => url, "method" => "POST", "body" => "{}"})

      assert {:ok, %{outcome: "ok"}} =
               Jido.Exec.run(Http, %{settings: settings, input: %{}}, context)

      assert_received {:origin, header}
      header
    end

    test "signs its run's origin only for the site's own host", ctx do
      site_id = ctx.public_site.id
      from = origin(Ash.UUID.generate(), 1)

      assert [header] = sent_header("http://93.184.215.14/x", %{origin: from, site_id: site_id})
      assert Origin.verify(header, site_id) == from
      assert Origin.verify(header, ctx.site.id) == nil

      assert sent_header("http://93.184.215.14/x", %{origin: from, site_id: ctx.site.id}) == []
      assert sent_header("http://93.184.215.14/x", %{site_id: site_id}) == []
    end
  end

  describe "the Audit" do
    defp warned(site_id, url) do
      draft = %{
        "meta" => %{"name" => "Calls"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "call",
            "group" => "main",
            "type" => "http",
            "name" => "Call it",
            "settings" => %{"url" => url, "method" => "POST"}
          }
        ]
      }

      {:ok, definition} = Draft.definition(draft)
      for %{rule: "own_address"} = found <- Definition.warnings(definition, site_id), do: found
    end

    test "warns about a step that calls the site itself where its chain is lost, on the step",
         ctx do
      assert [%{step: "call", message: message}] =
               warned(ctx.site.id, "http://localhost/shop/import")

      assert unmarked(message) =~ "Call it calls an address of this site itself, outside its API"

      for kept <- ~w(/webhooks/automation/x/y /mcp/dev /api/json/v1/pages /gql),
          do: assert(warned(ctx.site.id, "http://localhost" <> kept) == [])

      assert warned(ctx.site.id, "https://93.184.215.14/x") == []
      assert warned(nil, "http://localhost/x") == []
    end
  end
end
