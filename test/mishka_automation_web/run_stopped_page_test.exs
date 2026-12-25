# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunStoppedPageTest do
  @moduledoc """
  A run whose model call a budget or a provider's cap refuses for good (#269), against the stand-in
  provider: it fails at the first try with no retry, the page says what to do about it, and links
  the budget or the provider's Limits, for a site admin and a master.
  """
  # serve_localhost!/1 caches the master site for the node, and the stand-in's provider is a plugin
  # on a global event.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Budget, ModelProvider}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Run.Page

  setup :serve_localhost!

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    %{provider: provider} =
      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => {"0", "10000"}}
      )

    %{provider: provider}
  end

  # A step whose call may cost $1: at most 100 tokens out at $10,000 a million.
  defp run!(ctx, group \\ %{}, limits \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Writes"},
      "triggers" => [%{"type" => "manual"}],
      "limits" => limits,
      "groups" => [Map.merge(%{"key" => "main", "name" => "Main"}, group)],
      "steps" => [
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"prompt" => "Reply kindly.", "max_tokens" => 100},
          "retry" => %{"max_attempts" => 3}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    {:ok, read} = Page.read(run.id, ctx.admin)
    read
  end

  defp attempts(ctx, run), do: run |> step_runs(opts(ctx)) |> Enum.map(& &1.attempt)

  defp cap!(ctx, cap) do
    ModelProvider
    |> Ash.get!(ctx.provider.id, tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_update(
      :update,
      %{limits: %{"cap" => cap, "at_cap" => "stop"}},
      opts(ctx)
    )
    |> Ash.update!()
  end

  defp master_conn do
    ["admin:dashboard:*"]
    |> create_user_with_permissions!()
    |> then(&(build_conn_for_host() |> log_in(&1)))
  end

  # The form is given the field the refusal names to open on, none when it names none. A focus sent
  # beside the form's own is not kept by the browser, so none is sent.
  # TODO: read the mark of `focus_field` in the form (`#...-field-per_run[data-panel-focus]`) once
  # gervaz with mishka_gervaz#82 is released.
  defp focused!(page, field) do
    {:ok, %{assigns: %{budget_form: form}}} = Phoenix.LiveView.Debug.socket(page.pid)
    assert form.focus == field
    refute_push_event(page, "gervaz:exec-js", %{js: _focus}, 0)
    field && assert has_element?(page, "form[id^=trust-budget-form] input[name$='[#{field}]']")
  end

  for {name, attrs, advice, field} <- [
        {"what one run may spend", [cap: 100, per_run: "0.5"],
         ~s(Raise "At most, for one run" in that budget), "per_run"},
        {"a day's budget its call alone would pass", [cap: "0.5", period: :day],
         "Raise that amount", nil}
      ],
      who <- [:site_admin, :master] do
    test "#{name}: one try, what to do, and a link to the budget: #{who}", ctx do
      conn = if unquote(who) == :master, do: master_conn(), else: ctx.conn

      budget!(ctx.site,
        cap: 200,
        period: unquote(if(attrs[:period] == :day, do: :month, else: :day))
      )

      budget = budget!(ctx.site, unquote(attrs))
      run = run!(ctx)

      assert run.state == :failed
      assert run.error =~ "Stopped: "
      assert attempts(ctx, run) == [1]
      refute_received {:ai_stand_in, _port, _seen}

      {:ok, view, _html} = live(conn, "/admin/dashboard/automation/runs/#{run.id}")
      assert has_element?(view, "[data-panel=failed]", unquote(advice))

      assert {:error, {:live_redirect, %{to: to}}} =
               view |> element("[data-testid=run-open-budget]") |> render_click()

      assert to =~ "budget=#{budget.id}"
      {:ok, page, _html} = live(conn, to)
      render_async(page)
      assert_push_event(page, "gervaz:exec-js", %{target: "trust-budget-window"})
      focused!(page, unquote(field))
    end
  end

  for who <- [:site_admin, :master] do
    test "the budget of its group: one try, the group named, and a link to its tab: #{who}",
         ctx do
      conn = if unquote(who) == :master, do: master_conn(), else: ctx.conn
      run = run!(ctx, %{"name" => "Letters", "budget" => 0.5})

      assert run.state == :failed
      assert attempts(ctx, run) == [1]
      refute_received {:ai_stand_in, _port, _seen}

      {:ok, view, _html} = live(conn, "/admin/dashboard/automation/runs/#{run.id}")
      assert has_element?(view, "[data-testid=run-held-by-group]", ~s(the group "Letters"))
      refute has_element?(view, "[data-testid=run-open-budget]")

      assert has_element?(
               view,
               "[data-testid=run-open-group][href*='#{run.workflow_id}/edit?group=main']"
             )

      assert {%{group: "main"}, []} = queries(fn -> Page.held_by(run, ctx.admin) end)
    end
  end

  test "the budget of a group with tries of its own is named too", ctx do
    rules = %{"retry" => %{"times" => 1, "then" => "fail"}}
    run = run!(ctx, %{"name" => "Letters", "budget" => 0.5, "rules" => rules})

    refute run.error =~ "budget"
    assert %{group: "main", title: title} = Page.held_by(run, ctx.admin)
    assert unmarked(title) =~ ~s(the budget for the group "Letters")
  end

  test "the most a run may spend is named, with a link to the workflow", ctx do
    run = run!(ctx, %{}, %{"max_cost" => 0.5})
    assert run.error =~ "one run of this workflow"

    {:ok, view, _html} = live(ctx.conn, "/admin/dashboard/automation/runs/#{run.id}")
    assert has_element?(view, "[data-testid=run-held-by-group]", "one run of this workflow")

    assert has_element?(
             view,
             "[data-testid=run-open-group][href$='#{run.workflow_id}/edit']",
             "Open the workflow"
           )
  end

  test "a provider's cap: one try, and a link to its Limits; none for who may not read it", ctx do
    provider = cap!(ctx, 5)
    usage!(ctx.site, provider: provider.kind, provider_id: provider.id, cost: "4.50")
    run = run!(ctx)

    assert run.error =~ "Raise the cap in the provider's Limits"
    assert attempts(ctx, run) == [1]
    assert {%{path: path}, reads} = queries(fn -> Page.held_by(run, ctx.admin) end)
    assert path =~ "#{provider.slug}"
    assert path =~ "limits"
    assert [_, _] = reads

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    assert Page.held_by(run, viewer) == nil
  end

  test "a run that failed for another reason, or whose budget is gone, has no link", ctx do
    budget = budget!(ctx.site, cap: 100, per_run: "0.5")
    run = run!(ctx)

    assert {nil, []} =
             queries(fn -> Page.held_by(%{run | error: "The page is gone."}, ctx.admin) end)

    Budget |> Ash.get!(budget.id, opts(ctx)) |> Ash.destroy!(opts(ctx))
    assert Page.held_by(run, ctx.admin) == nil
  end
end
