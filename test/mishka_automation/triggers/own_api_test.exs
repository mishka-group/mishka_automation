# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.OwnApiTest do
  @moduledoc """
  A change a run makes through its site's own API keeps the run's chain (#147): the signed header of
  its call puts the run's origin in the request's Ash context, so the event the change fires does not
  start the run's own workflow again, starts another one level deeper and stops at the site's depth.
  A person's request, and one with a forged header or another site's, starts a new chain. An
  extension's code inside a step, and a step of a memory run, hand the origin on themselves.
  """

  # The taps, the compiled events, the settings cache and the job queue are every test's.
  use MishkaAutomation.Test.Case, async: false

  import Plug.Conn
  import Plug.Test, only: [conn: 3]

  require Ash.Query

  alias MishkaAutomation.{API, Memory, Signal}
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Test.TouchPage
  alias MishkaAutomation.Triggers.Taps
  alias MishkaCmsCore.Runtime.Page
  alias MishkaCmsCore.Runtime.Plugs.{AdminSurfacePlug, ApiTenantLookupPlug}

  defmodule JsonApi do
    @moduledoc false
    use AshJsonApi.Router, domains: [MishkaCmsCore.Runtime]
  end

  @saved "cms_core:page:after_save"
  @rights ["admin:dashboard:automation:*", "admin:api:*"]

  setup_all do
    MishkaInstaller.Event.Discovery.refresh()
  end

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.TouchPageSteps)
    TouchPage.reset()
    one = site()
    other = site()

    on_exit(fn ->
      for ctx <- [one, other], do: Taps.put(ctx.site.id, %{})
      :sys.get_state(Taps)
    end)

    Map.merge(one, %{other: other, heard: watch_telemetry([Taps.heard_event()])})
  end

  # A site with a workflow that listens on its pages, and one of its pages.
  defp site do
    site = create_site!()
    admin = create_user_with_permissions!(@rights, site_id: site.id)
    project = create_project!(name: "Loops", actor: admin, tenant: site.id)
    ctx = %{site: site, admin: admin, project: project}
    page = create_page!(site_id: site.id, title: "a")

    Map.merge(ctx, %{
      page: page,
      flow: workflow(ctx, %{"type" => "event", "settings" => %{"event" => @saved}})
    })
  end

  defp workflow(ctx, trigger) do
    draft = %{
      "meta" => %{"name" => "Listens"},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "log",
          "group" => "g",
          "name" => "Log",
          "type" => "flow.log",
          "settings" => %{"message" => "heard"}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    :sys.get_state(Taps)
    workflow
  end

  defp origin(workflow_id, depth),
    do: %{workflow_id: workflow_id, run_id: Ash.UUID.generate(), depth: depth}

  # The API's pipeline, as the host mounts it: the site of the request's host, then who calls, then
  # the surface, then the domain's own JSON:API.
  defp patch(ctx, title, header) do
    body = JSON.encode!(%{data: %{type: "page", attributes: %{title: title}}})

    :patch
    |> conn("/v1/tenant/admin/runtime/page/#{ctx.page.id}", body)
    |> Map.put(:host, ctx.site.host)
    |> put_req_header("content-type", "application/vnd.api+json")
    |> put_req_header("accept", "application/vnd.api+json")
    |> then(&if(header, do: put_req_header(&1, Origin.header(), header), else: &1))
    |> ApiTenantLookupPlug.call(ApiTenantLookupPlug.init([]))
    |> Ash.PlugHelpers.set_actor(ctx.admin)
    |> AdminSurfacePlug.call(:api)
    |> JsonApi.call(JsonApi.init([]))
  end

  defp changed!(ctx, title, header) do
    assert %{status: 200} = patch(ctx, title, header)
    assert Ash.get!(Page, ctx.page.id, tenant: ctx.site.id, authorize?: false).title == title
  end

  defp outcome(ctx, site_id) do
    ref = ctx.heard
    assert_receive {_event, ^ref, _measurements, %{site_id: ^site_id, outcome: outcome}}
    drain()
    outcome
  end

  defp depths(ctx), do: opts(ctx) |> MishkaAutomation.list_runs!() |> Enum.map(& &1.signal_depth)

  defp notes(ctx),
    do:
      Signal
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(&{&1.outcome, &1.note})

  describe "a change over the site's API" do
    test "by a run of the workflow that listens does not start it again", ctx do
      changed!(ctx, "b", Origin.sign(origin(ctx.flow.id, 0), ctx.site.id))

      assert outcome(ctx, ctx.site.id) == :queued
      assert depths(ctx) == []
      assert notes(ctx) == [{:skipped, Origin.same_workflow_note()}]
    end

    test "by a run of another workflow starts it one deeper, until the site's depth", ctx do
      another = Ash.UUID.generate()
      changed!(ctx, "b", Origin.sign(origin(another, 1), ctx.site.id))
      assert outcome(ctx, ctx.site.id) == :queued
      assert depths(ctx) == [2]

      deepest = Origin.limit(ctx.site.id)
      changed!(ctx, "c", Origin.sign(origin(another, deepest), ctx.site.id))
      assert outcome(ctx, ctx.site.id) == :too_deep
      assert depths(ctx) == [2]
    end

    test "by a person, or with a header that does not check out, starts a new chain", ctx do
      own = Origin.sign(origin(ctx.flow.id, 2), ctx.site.id)
      theirs = Origin.sign(origin(ctx.flow.id, 2), ctx.other.site.id)

      for {title, header} <- [{"b", nil}, {"c", own <> "x"}, {"d", theirs}] do
        changed!(ctx, title, header)
        assert outcome(ctx, ctx.site.id) == :queued
      end

      assert depths(ctx) == [0, 0, 0]
    end

    test "on another site is that site's own: a run's header of this one says nothing there",
         ctx do
      changed!(ctx.other, "b", Origin.sign(origin(ctx.flow.id, 2), ctx.site.id))

      assert outcome(ctx, ctx.other.site.id) == :queued
      assert depths(ctx.other) == [0]
      assert depths(ctx) == []
    end
  end

  describe "code that runs inside a step" do
    test "starts a run as the next in the step's chain, never its own workflow, nor past the depth",
         ctx do
      by_hand = workflow(ctx, %{"type" => "manual"})

      start = fn from ->
        API.start_run(ctx.site.id, ctx.admin, by_hand.id, %{}, origin: from)
      end

      assert {:ok, %{signal_depth: 2}} = start.(origin(ctx.flow.id, 1))
      assert {:ok, %{signal_depth: 0}} = start.(nil)
      assert {:error, _own} = start.(origin(by_hand.id, 0))
      assert {:error, _deep} = start.(origin(ctx.flow.id, Origin.limit(ctx.site.id)))
      assert depths(ctx) |> Enum.sort() == [0, 2]

      master = create_user_with_permissions!(["*"], site_id: nil)

      assert {:ok, %{signal_depth: 1}} =
               API.start_run(ctx.site.id, master, by_hand.id, %{}, origin: origin(ctx.flow.id, 0))

      assert {:error, _own} =
               API.start_run(ctx.site.id, master, by_hand.id, %{}, origin: origin(by_hand.id, 0))
    end

    test "sends a signal its own workflow does not hear, and another one level deeper", ctx do
      listens = workflow(ctx, %{"type" => "signal", "settings" => %{"name" => "order.paid"}})
      send = &API.signal(ctx.site.id, "order.paid", %{}, origin: &1)

      assert {:ok, 1} = send.(origin(listens.id, 0))
      drain()
      assert depths(ctx) == []

      assert {:ok, 1} = send.(origin(ctx.flow.id, 0))
      drain()
      assert depths(ctx) == [1]
      assert [{:skipped, _own}, {:started, nil}] = notes(ctx)
    end
  end

  test "a memory run's step that writes hands its run's origin on", ctx do
    plan =
      MishkaAutomation.Test.Memory.plan!(
        [%{"id" => "touch", "type" => "test.touch_page_in_memory"}],
        [],
        site_id: ctx.site.id,
        workflow_id: ctx.flow.id
      )

    {:ok, _on} = MishkaCmsCore.Settings.put(Memory.sites_key(), [ctx.site.id])
    assert {:ok, _answer} = Memory.call(plan, %{"id" => ctx.page.id})

    assert outcome(ctx, ctx.site.id) == :queued
    assert notes(ctx) == [{:skipped, Origin.same_workflow_note()}]
  end
end
