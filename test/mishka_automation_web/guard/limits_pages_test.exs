# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.LimitsPagesTest do
  @moduledoc """
  The limits on words from outside (#392) as people meet them: the Limits and Known writers windows of a trigger, for the site's admin
  and for a master on All sites, the page of a start that waits, and the site's own numbers in Settings.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{GuardWriter, Run, Scope, Trigger}

  @engine %{private: %{ash_oban?: true}}

  setup :serve_localhost!

  setup %{site: site} do
    ctx = live_workflow(%{"type" => "manual"}, site: site)

    trigger =
      MishkaAutomation.add_trigger!(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts(ctx)
      )

    Map.merge(ctx, %{trigger: trigger, master: create_user_with_permissions!(["*"])})
  end

  defp tab(ctx, person) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(person)
      |> live("/admin/dashboard/automation/workflows/#{ctx.workflow.id}?tab=triggers")

    render_async(view)
    view
  end

  defp again(ctx), do: Ash.get!(Trigger, ctx.trigger.id, tenant: ctx.site.id, authorize?: false)
  defp card(ctx), do: "[data-testid=trigger-#{ctx.trigger.id}]"

  describe "a trigger's limits" do
    test "are set by the site's admin and by a master on All sites, and an empty box follows the site",
         ctx do
      for {person, number} <- [{ctx.admin, 7}, {ctx.master, 9}] do
        view = tab(ctx, person)
        view |> element("#{card(ctx)} [data-testid=trigger-limits]") |> render_click()
        form = element(view, "#trigger-limits-window form")
        html = form |> render() |> unmarked()
        refute html =~ "Pick a site"
        assert html =~ "Empty follows the site: 20."
        assert html =~ "Empty follows the site: no limit."

        render_submit(form, %{
          "form" => %{
            "writer_in" => "sender.login",
            "writer_day" => "#{number}",
            "door_day" => ""
          }
        })

        render(view)
        assert again(ctx).limits == %{"writer_in" => "sender.login", "writer_day" => number}
      end
    end

    test "say under its own box what is wrong, and nothing is saved", ctx do
      view = tab(ctx, ctx.admin)
      view |> element("#{card(ctx)} [data-testid=trigger-limits]") |> render_click()

      html =
        view
        |> element("#trigger-limits-window form")
        |> render_submit(%{"form" => %{"writer_day" => "-3", "money_day" => "1"}})

      assert html <> render(view) =~ "100"
      assert again(ctx).limits == %{}
    end

    test "are no matter for who may not publish", ctx do
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      view = tab(ctx, viewer)
      assert has_element?(view, card(ctx))

      for id <- ~w(trigger-limits trigger-known-writers),
          do: refute(has_element?(view, "[data-testid=#{id}]"))
    end

    test "are not offered for a schedule", ctx do
      schedule =
        MishkaAutomation.add_trigger!(
          %{workflow_id: ctx.workflow.id, type: "schedule", settings: %{"cron" => "0 2 * * *"}},
          opts(ctx)
        )

      refute ctx
             |> tab(ctx.admin)
             |> has_element?("[data-testid=trigger-#{schedule.id}] [data-testid=trigger-limits]")
    end
  end

  describe "known writers" do
    defp known(ctx),
      do:
        GuardWriter
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.map(& &1.name)
        |> Enum.sort()

    defp writers(view, ctx) do
      view |> element("#{card(ctx)} [data-testid=trigger-known-writers]") |> render_click()
      render_async(view)
      view
    end

    test "ask for the field first", ctx do
      view = ctx |> tab(ctx.admin) |> writers(ctx)
      assert has_element?(view, "[data-testid=trigger-writers-none]", "which field of a call")
      refute has_element?(view, "[data-testid=trigger-writers-add]")
    end

    test "are added, found and taken away by the site's admin and by a master on All sites",
         ctx do
      {:ok, _} =
        Scope.update(
          ctx.trigger,
          :set_limits,
          %{limits: %{"writer_in" => "sender.login"}},
          ctx.admin
        )

      for person <- [ctx.admin, ctx.master] do
        view = ctx |> tab(person) |> writers(ctx)

        for name <- ["octocat", "hubot"] do
          view
          |> element("#trigger-writers-window form[id^=guard-writer-]")
          |> render_submit(%{"form" => %{"name" => name}})

          render_async(view)
        end

        assert known(ctx) == ["hubot", "octocat"]
        assert has_element?(view, "[data-testid=guard-writer][data-name=octocat]")

        view
        |> element("[data-testid=guard-writers-table] form")
        |> render_change(%{"q" => "HUB"})

        render_async(view)
        refute has_element?(view, "[data-testid=guard-writer][data-name=octocat]")

        view |> element("[data-name=hubot] [data-testid=guard-writer-off]") |> render_click()
        render_async(view)
        refute has_element?(view, "[data-testid=guard-writer][data-name=hubot]")
        assert known(ctx) == ["octocat"]

        GuardWriter
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.each(&Scope.destroy(&1, :remove, ctx.admin))
      end
    end
  end

  describe "a start that waits at a limit" do
    setup ctx do
      {:ok, trigger} =
        Scope.update(ctx.trigger, :set_limits, %{limits: %{"door_day" => "1"}}, ctx.admin)

      for text <- ["one thing", "two things"] do
        {:ok, _signal} =
          MishkaAutomation.fire_trigger(trigger, %{payload: %{"text" => text}},
            tenant: ctx.site.id,
            context: @engine
          )
      end

      [run] =
        Run
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.filter(&(&1.state == :held))

      Map.put(ctx, :run, run)
    end

    defp page(ctx, person) do
      {:ok, view, _html} =
        build_conn_for_host()
        |> log_in(person)
        |> live("/admin/dashboard/automation/runs/#{ctx.run.id}")

      render_async(view)
      view
    end

    test "says why and until when, and a person lets it begin", ctx do
      for person <- [ctx.admin, ctx.master] do
        view = page(ctx, person)
        text = view |> element("[data-testid=run-held-text]") |> render() |> unmarked()
        assert text =~ "came through this door today"
        assert text =~ "begins by itself"
        assert has_element?(view, "[data-testid=run-let-begin]")
      end

      view = page(ctx, ctx.master)
      view |> element("[data-testid=run-let-begin]") |> render_click()
      refute has_element?(view, "[data-testid=run-let-begin]")
      refute Ash.get!(Run, ctx.run.id, tenant: ctx.site.id, authorize?: false).held_for == :guard
    end

    test "offers nothing to a viewer", ctx do
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        opts(ctx)
      )

      view = page(ctx, viewer)
      assert has_element?(view, "[data-testid=run-held-text]")
      refute has_element?(view, "[data-testid=run-let-begin]")
    end
  end
end
