# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ProviderTestItTest do
  @moduledoc """
  "Test it" on one model provider's page (#263): the press queues the conformance test as a job,
  the page shows its three steps and each check live (a second tab too), and its end; the job's
  calls run in the job, never in the page's process. As a site admin, as a master on the site they
  picked, and refused for a provider of another site.
  """
  # The stand-in kind is plugged in on a global event, and serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Model, ModelProvider}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!

  setup %{site: site} do
    AI.plug_stand_in()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{admin: admin, site_conn: log_in(build_conn_for_host(), admin)}
  end

  defp provider!(site, admin, opts \\ []) do
    stand_in = AI.stand_in!([])

    made =
      AI.provider!(
        stand_in,
        [
          actor: admin,
          tenant: site.id,
          kind: :stand_in,
          models: ["stand-in-small"],
          prices: %{"stand-in-small" => {Decimal.new("1"), Decimal.new("5")}},
          conformed: false
        ] ++ opts
      )

    Map.put(made, :stand_in, stand_in)
  end

  defp open(conn, provider) do
    {:ok, view, _html} = live(conn, Routes.provider_path(provider.slug))
    view
  end

  # Each render waits for the messages sent to the page before it.
  defp settled(view) do
    render(view)
    render(view)
  end

  defp press(view), do: view |> element("[data-testid=provider-test]") |> render_click()

  defp run_jobs, do: Oban.drain_queue(queue: :automation)

  defp text(view, testid),
    do:
      view
      |> element("[data-testid=#{testid}]")
      |> render()
      |> String.replace(~r/<[^>]*>/, "")
      |> unmarked()
      |> String.split()
      |> Enum.join(" ")

  describe "as a site admin" do
    test "the press shows the test running, here and in a second tab, and makes no call", ctx do
      %{provider: provider} = provider!(ctx.site, ctx.admin)

      view = open(ctx.site_conn, provider)
      other = open(ctx.site_conn, provider)
      assert text(view, "provider-test") =~ "Test it"
      # A provider whose key was sealed in the last hour and never tested is "Connected just now".
      assert has_element?(view, "[data-testid=provider-band][data-state=new]")

      press(view)

      assert text(view, "provider-state") =~ "Testing…"
      assert text(view, "provider-test") =~ "Testing…"
      assert text(view, "provider-band-title") =~ "Testing #{provider.name}"

      assert text(view, "provider-band-text") ==
               "One small call for each model: typed output, a tool call, a long input."

      assert text(view, "provider-test-now") == "Checking the key…"
      assert view |> element("[data-testid=provider-test-bar]") |> render() =~ "width: 20%"
      assert %ModelProvider{testing_at: %DateTime{}} = reread(provider, ctx.site)

      # The press made no call: the page only asked.
      refute_received {:ai_stand_in, _port, _seen}

      # The second tab hears the row change and shows the test running too.
      assert unmarked(settled(other)) =~ "Testing #{provider.name}"

      # A second press while it runs is told to wait.
      press(view)
      assert unmarked(settled(view)) =~ "The test is still running. It takes a few seconds."
    end

    test "the job runs it and the page shows the end, in every open tab", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx.site, ctx.admin)

      view = open(ctx.site_conn, provider)
      other = open(ctx.site_conn, provider)
      press(view)

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))
      assert %{success: 1} = run_jobs()

      # The calls ran in the job, in this test's process: the stand-in told it every request.
      assert %{wire: :anthropic} = AI.assert_asked(stand_in)

      html = unmarked(settled(view))
      assert text(view, "provider-band-title") == "All its models passed"

      assert text(view, "provider-band-text") ==
               "1 model answered and passed the conformance test just now."

      assert html =~ "#{provider.name} answered. 1 model passed the conformance test."
      assert html =~ "Passed just now"
      assert text(view, "provider-state") =~ "Connected"

      assert view |> render() |> String.split(~s(data-testid="provider-test-line")) |> length() ==
               11

      assert unmarked(settled(other)) =~ "All its models passed"

      assert %Model{conformance_at: %DateTime{}} =
               Ash.get!(Model, model.id, authorize?: false, tenant: ctx.site.id)

      assert %ModelProvider{testing_at: nil, conformance_at: %DateTime{}} =
               reread(provider, ctx.site)
    end

    test "a model that does not pass is named, with the check that failed", ctx do
      %{provider: provider, stand_in: stand_in} = provider!(ctx.site, ctx.admin)
      view = open(ctx.site_conn, provider)
      press(view)

      turns =
        provider
        |> AI.conformance_turns("stand-in-small")
        |> Enum.map(fn
          {:object, _place} -> {:object, %{"city" => "Paris", "country" => ""}}
          turn -> turn
        end)

      AIStandIn.add!(stand_in, turns)
      run_jobs()
      settled(view)

      assert text(view, "provider-band-title") == "Not every model passed"

      assert text(view, "provider-band-text") =~
               "did not pass &quot;Typed output&quot;: Its answer left the shape empty."

      assert text(view, "provider-test-line-why") ==
               "Typed output: Its answer left the shape empty."

      assert unmarked(render(view)) =~ "Did not pass on"
    end

    test "a provider that passed once says its last test, not the one it passed", ctx do
      %{provider: provider, models: %{"stand-in-small" => model}, stand_in: stand_in} =
        provider!(ctx.site, ctx.admin)

      view = open(ctx.site_conn, provider)
      press(view)
      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))
      run_jobs()
      settled(view)

      press(view)

      turns =
        provider
        |> AI.conformance_turns("stand-in-small")
        |> Enum.map(fn
          {:object, _place} -> {:object, %{"city" => "Paris", "country" => ""}}
          turn -> turn
        end)

      AIStandIn.add!(stand_in, turns)
      run_jobs()
      settled(view)

      assert %ModelProvider{conformance_at: %DateTime{}} = reread(provider, ctx.site)
      assert %Model{conformance_at: %DateTime{}} = Ash.reload!(model, authorize?: false)

      again = open(ctx.site_conn, provider)
      html = unmarked(render(again))
      assert html =~ "Did not pass on"
      refute html =~ "Passed on"
    end

    test "a refused key stops the test at its first call, and the band says so", ctx do
      %{provider: provider, stand_in: stand_in} = provider!(ctx.site, ctx.admin)
      view = open(ctx.site_conn, provider)
      press(view)

      AIStandIn.add!(stand_in, [{:status, 401}])
      run_jobs()
      settled(view)

      assert_received {:ai_stand_in, _port, _first}
      refute_received {:ai_stand_in, _port, _second}

      assert text(view, "provider-band-text") =~
               "The provider refused the key. Replace the key, then test it again."

      refute has_element?(view, "[data-testid=provider-test-line][data-state=failed]")
    end
  end

  describe "as a master" do
    test "on the site they picked, the press runs the site's test", ctx do
      master = create_admin("master263@example.com")
      :ok = AdminSite.keep(master, ctx.site.id)
      conn = log_in(build_conn_for_host(), master)

      %{provider: provider, stand_in: stand_in} = provider!(ctx.site, ctx.admin)
      view = open(conn, provider)

      press(view)
      assert text(view, "provider-state") =~ "Testing…"
      assert %ModelProvider{tested_by_id: tested_by} = reread(provider, ctx.site)
      assert tested_by == master.id

      AIStandIn.add!(stand_in, AI.conformance_turns(provider, "stand-in-small"))
      run_jobs()

      assert unmarked(settled(view)) =~ "All its models passed"
      assert %ModelProvider{conformance_at: %DateTime{}} = reread(provider, ctx.site)
    end
  end

  describe "another site's provider" do
    test "is not here for a site admin, and its test is refused", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      %{provider: theirs} = provider!(other, other_admin)

      {:ok, view, _html} = live(ctx.site_conn, Routes.provider_path(theirs.slug))
      assert unmarked(render(view)) =~ "This provider is not here"
      refute has_element?(view, "[data-testid=provider-test]")

      shaped = Providers.find(other.id, theirs.slug)
      assert {:error, %Ash.Error.Forbidden{}} = Providers.test(ctx.admin, shaped)

      assert %ModelProvider{testing_at: nil} = reread(theirs, other)
      assert %{success: 0, failure: 0} = run_jobs()
    end
  end

  describe "a provider that cannot be tested" do
    test "one turned off is told to be turned on first", ctx do
      %{provider: provider} = provider!(ctx.site, ctx.admin)

      provider
      |> Ash.Changeset.for_update(:update, %{turned_off: true, reason: "Paused"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert {:error, sentence} =
               Providers.test(ctx.admin, Providers.find(ctx.site.id, provider.slug))

      assert unmarked(sentence) == "It is turned off. Turn it on first, then test it."
    end
  end

  defp reread(provider, site),
    do: Ash.get!(ModelProvider, provider.id, authorize?: false, tenant: site.id)
end
