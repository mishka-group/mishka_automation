# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.SettingsPartTest do
  @moduledoc """
  The Triggers part of Settings (#31): the kinds with how many workflows start that way, a kind's
  drawer, the defaults form (saved, and "a webhook must be signed" taking "Nothing" away from the
  trigger form), and the live signal log with its filter, Hold and Follow again, and a line's
  drawer.
  """

  # serve_localhost!/1 caches the master site for the whole node; the settings cache is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Signal
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaAutomation.Triggers.TriggerForm
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/settings?section=triggers"
  @engine %{private: %{ash_oban?: true}}

  setup :serve_localhost!

  setup %{site: site} do
    ctx =
      live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        site: site
      )

    [row] = MishkaAutomation.list_triggers!(ctx.workflow.id, actor: ctx.admin, tenant: site.id)
    ctx |> Map.put(:row, row) |> Map.put(:conn, log_in(build_conn_for_host(), ctx.admin))
  end

  defp open(ctx) do
    {:ok, view, _html} = live(ctx.conn, @path)
    view
  end

  defp fire(row, given),
    do: MishkaAutomation.fire_trigger(row, given, tenant: row.site_id, context: @engine)

  test "each kind shows how many workflows start that way, and opens its drawer", ctx do
    view = open(ctx)

    assert has_element?(view, "[data-testid=settings-menu-triggers][aria-selected=true]")
    assert has_element?(view, "[data-testid=settings-trigger-kind-schedule]", "1")
    assert has_element?(view, "[data-testid=settings-trigger-kind-webhook]", "0")

    view |> element("[data-testid=settings-trigger-kind-schedule]") |> render_click()

    assert has_element?(
             view,
             "[data-testid=settings-trigger-kind-drawer]",
             "Is the same event already being handled?"
           )

    assert has_element?(
             view,
             "[data-testid=settings-trigger-kind-drawer]",
             "None in the last minutes"
           )

    view |> element("[data-testid=settings-trigger-kind-defaults]") |> render_click()
    assert has_element?(view, "#trigger-defaults-1-form")
  end

  test "a workflow published elsewhere moves its kind's count without a reload", ctx do
    count = fn view ->
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=settings-trigger-kind-schedule] span.text-lg")
      |> LazyHTML.text()
      |> String.trim()
    end

    view = open(ctx)
    assert count.(view) == "1"

    published_workflow!(
      name: "Morning check",
      project_id: ctx.project.id,
      draft: trigger_draft(%{"type" => "schedule", "settings" => %{"cron" => "0 6 * * *"}}),
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    settled(view)
    assert count.(view) == "2"
  end

  test "the kinds are the installed trigger types in order, with no chat no plugin adds", ctx do
    view = open(ctx)

    html = render(view)

    places =
      for key <- ~w(manual schedule webhook event signal) do
        {place, _length} = :binary.match(html, ~s(data-testid="settings-trigger-kind-#{key}"))
        place
      end

    assert places == Enum.sort(places)
    refute has_element?(view, "[data-testid=settings-trigger-kind-chat]")
    refute html =~ "A chat message"
  end

  test "a signal arrives live; Hold keeps it back and Follow again shows it", ctx do
    view = open(ctx)
    assert has_element?(view, "[data-testid=settings-signals-empty]")

    {:ok, _signal} = fire(ctx.row, %{event_id: "one"})
    settled(view)
    assert has_element?(view, "[data-testid=settings-signal-outcome-started]")
    assert has_element?(view, "[data-testid=settings-signals-today]", words("1 today"))

    view |> element("[data-testid=settings-signals-hold]") |> render_click()
    {:ok, _signal} = fire(ctx.row, %{event_id: "one"})
    settled(view)
    refute has_element?(view, "[data-testid=settings-signal-outcome-repeated]")
    assert has_element?(view, "[data-testid=settings-signals-follow]", words("(1)"))

    view |> element("[data-testid=settings-signals-follow]") |> render_click()
    assert has_element?(view, "[data-testid=settings-signal-outcome-repeated]")

    view |> element("[data-testid=settings-signals-shown-started]") |> render_click()
    refute has_element?(view, "[data-testid=settings-signal-outcome-repeated]")
    assert has_element?(view, "[data-testid=settings-signal-outcome-started]")

    view |> element("[data-testid=settings-signal-line]") |> render_click()
    assert has_element?(view, "[data-testid=settings-signal-drawer]", words("started a run"))
    assert has_element?(view, "#settings-signal-title", words("Nightly check"))

    assert has_element?(
             view,
             "[data-testid=settings-signal-open-workflow]",
             words("Nightly check")
           )
  end

  describe "the signals of every site" do
    setup do
      other =
        live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 3 * * *"}},
          site: automation_site(%{}).site
        )

      [row] =
        MishkaAutomation.list_triggers!(other.workflow.id,
          actor: other.admin,
          tenant: other.site.id
        )

      master = create_user_with_permissions!(["admin:dashboard:*"])
      AdminSite.keep(master, AdminSite.all())

      %{other: other, other_row: row, master: log_in(build_conn_for_host(), master)}
    end

    test "a master on All sites reads them as they arrive, each with its site, and opens one",
         ctx do
      {:ok, _signal} = fire(ctx.row, %{event_id: "one"})
      view = open(%{conn: ctx.master})
      assert has_element?(view, "[data-testid=settings-signal-site]", ctx.site.name)
      refute has_element?(view, "[data-testid=settings-signal-site]", ctx.other.site.name)

      {:ok, theirs} = fire(ctx.other_row, %{event_id: "two"})
      settled(view)
      assert has_element?(view, "[data-testid=settings-signal-site]", ctx.other.site.name)
      assert has_element?(view, "[data-testid=settings-signals-today]", words("2 today"))

      view
      |> element("[data-testid=settings-signal-line][phx-value-id='#{theirs.id}']")
      |> render_click()

      assert has_element?(view, "[data-testid=settings-signal-drawer]", ctx.other.site.name)
    end

    test "a site admin hears and opens none of another site's", ctx do
      view = open(ctx)
      {:ok, theirs} = fire(ctx.other_row, %{event_id: "two"})
      settled(view)
      refute has_element?(view, "[data-testid=settings-signal-line]")
      refute has_element?(view, "[data-testid=settings-signal-site]")

      view
      |> with_target("[data-testid=settings-triggers]")
      |> render_click("line", %{"id" => theirs.id})

      refute has_element?(view, "[data-testid=settings-signal-drawer]")
    end

    test "every site's log is a master's alone", ctx do
      {:ok, _signal} = fire(ctx.other_row, %{event_id: "two"})
      query = Ash.Query.for_read(Signal, :master_log, %{}, actor: ctx.admin)

      for tenant <- [nil, ctx.site.id, ctx.other.site.id],
          do: assert({:error, _refused} = Ash.read(query, tenant: tenant))
    end
  end

  test "a past signal keeps the name its trigger had when it arrived", ctx do
    Ash.Seed.update!(ctx.row, %{title: "A post was created"})
    {:ok, _signal} = fire(%{ctx.row | title: "A post was created"}, %{event_id: "one"})
    Ash.Seed.update!(ctx.row, %{title: "A post was changed"})

    view = open(ctx)
    assert has_element?(view, "[data-testid=settings-signal-line]", "A post was created")
    refute has_element?(view, "[data-testid=settings-signal-line]", "A post was changed")

    view |> element("[data-testid=settings-signal-line]") |> render_click()
    assert has_element?(view, "[data-testid=settings-signal-drawer]", "A post was created")
    refute has_element?(view, "[data-testid=settings-signal-drawer]", "A post was changed")
  end

  test "the defaults are saved; a signed site takes Nothing away from the trigger form", ctx do
    view = open(ctx)
    view |> element("[data-testid=settings-triggers-defaults]") |> render_click()

    html =
      view
      |> element("#trigger-defaults-1-form")
      |> render_submit(%{"form" => %{"dedupe_hours" => "500"}})

    assert unmarked(html) =~ "Between 1 and 168."
    assert Defaults.get("dedupe_hours", ctx.site.id) == 24

    view
    |> element("#trigger-defaults-1-form")
    |> render_submit(%{
      "form" => %{"dedupe_hours" => "48", "signed" => "true", "missed" => "skip"}
    })

    assert unmarked(render(settled(view))) =~ "The defaults for triggers are saved."
    assert Defaults.get("dedupe_hours", ctx.site.id) == 48
    assert unmarked(Defaults.get("missed", ctx.site.id)) == "skip"

    values = fn signed ->
      TriggerForm.verify_options(%{defaults: %{signed: signed}}) |> Enum.map(&elem(&1, 1))
    end

    refute "none" in values.(true)
    assert "none" in values.(false)
  end
end
