# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.UnreadableTest do
  @moduledoc """
  A live version that no longer builds says so once: one failed signal, one line in the log and one
  message to its owner, however many events come; its page says why nothing starts, and it starts again
  as soon as it builds or is published.
  """
  # The counts of the calls not kept are the node's.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  require Ash.Query

  alias MishkaAutomation.{Repo, Signal, StartCount, Workflow}
  alias MishkaAutomation.Triggers.TurnedAway
  alias MishkaAutomation.Workflow.Definition
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Notify.Notification

  @page "/admin/dashboard/automation/workflows/"

  setup :serve_localhost!

  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    draft = %{
      "meta" => %{"name" => "Reads a name"},
      "triggers" => [
        %{"type" => "event", "settings" => %{"event" => "cms_core:media:after_create"}}
      ],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "look",
          "group" => "g",
          "name" => "Look",
          "type" => "condition",
          "settings" => %{"rules" => [%{"path" => "input.name", "op" => "not_empty"}]}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
    [trigger] = MishkaAutomation.list_triggers!(workflow.id, opts)
    {:ok, opts: opts, workflow: workflow, trigger: trigger}
  end

  # As a version published before the event stopped handing the field.
  defp reads!(ctx, path) do
    Repo.query!(
      "UPDATE mishka_automation_versions SET definition = " <>
        "jsonb_set(definition, '{steps,0,settings,rules,0,path}', to_jsonb($2::text)) WHERE id = $1",
      [Ecto.UUID.dump!(ctx.workflow.live_version_id), path]
    )
  end

  defp heard(ctx) do
    {:ok, signal} =
      MishkaAutomation.fire_trigger(
        ctx.trigger,
        %{event_id: Ash.UUID.generate(), payload: %{"name" => "logo"}},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}}
      )

    signal.outcome
  end

  defp kept(ctx, outcome),
    do: Signal |> Ash.Query.filter(outcome == ^outcome) |> Ash.count!(tenant(ctx))

  defp told(ctx) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id and type == "automation:starts:unreadable")
    |> Ash.read!(tenant(ctx))
    |> Enum.map(&unmarked(&1.body))
  end

  defp marked(ctx), do: Ash.get!(Workflow, ctx.workflow.id, tenant(ctx)).unreadable_since
  defp tenant(ctx), do: [tenant: ctx.site.id, authorize?: false]

  test "ten events are one failed signal, one warning and one message; the rest are counted",
       ctx do
    reads!(ctx, "input.gone")
    {outcomes, log} = with_log(fn -> for _event <- 1..10, do: heard(ctx) end)

    assert Enum.uniq(outcomes) == [:failed]
    assert kept(ctx, :failed) == 1
    assert [_one] = Regex.scan(~r/started nothing/, log)
    assert [body] = told(ctx)
    assert body =~ ~s("Reads a name" is live but starts nothing. Its live version can no longer)

    :ok = TurnedAway.flush()
    assert StartCount |> Ash.sum!(:unlogged, tenant(ctx)) == 9
  end

  test "it starts again by itself once the version builds, and says so anew the next time", ctx do
    reads!(ctx, "input.gone")
    {_failed, _log} = with_log(fn -> heard(ctx) end)
    assert %DateTime{} = marked(ctx)

    reads!(ctx, "input.name")
    assert heard(ctx) == :started
    assert marked(ctx) == nil

    reads!(ctx, "input.gone")
    {_failed, _log} = with_log(fn -> heard(ctx) end)
    assert kept(ctx, :failed) == 2
  end

  test "its page and its row say why nothing starts, until it is published again", ctx do
    reads!(ctx, "input.gone")
    {_failed, _log} = with_log(fn -> heard(ctx) end)
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)

    for person <- [ctx.admin, master] do
      conn = log_in(build_conn_for_host(), person)
      {:ok, view, _html} = live(conn, @page <> ctx.workflow.id)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=workflow-banner][data-kind=unreadable]",
               "Correct it in the builder and publish it again"
             )

      {:ok, list, _html} = live(conn, @page)
      assert unmarked(render_async(list)) =~ "It is live, but nothing starts."
    end

    Workflow
    |> Ash.get!(ctx.workflow.id, ctx.opts)
    |> MishkaAutomation.publish_workflow!(%{}, ctx.opts)

    assert marked(ctx) == nil
    assert heard(ctx) == :started
  end

  describe "before anything tried to start it" do
    test "its page says why nothing would start, not Healthy, and writes nothing", ctx do
      email!(ctx, "not an address")
      conn = log_in(build_conn_for_host(), ctx.admin)
      {:ok, view, _html} = live(conn, @page <> ctx.workflow.id)
      render_async(view)

      banner = "[data-testid=workflow-banner][data-kind=unreadable]"
      assert has_element?(view, banner, "It is live, but nothing starts")

      assert view |> element(banner) |> render() |> unmarked() =~
               "read. Look: This is no email address: &quot;not an address&quot;. Correct it in the builder"

      assert has_element?(view, "[data-testid=workflow-state]", "Starts nothing")
      refute has_element?(view, "[data-testid=workflow-state]", "Healthy")
      assert marked(ctx) == nil

      # The start says the same sentence, and marks it.
      {outcome, _log} = with_log(fn -> heard(ctx) end)
      assert outcome == :failed
      assert Ash.get!(Workflow, ctx.workflow.id, tenant(ctx)).unreadable_why =~ "Look: This is no"
    end

    test "a version that builds keeps its own state", ctx do
      email!(ctx, "ana@example.org")
      conn = log_in(build_conn_for_host(), ctx.admin)
      {:ok, view, _html} = live(conn, @page <> ctx.workflow.id)
      render_async(view)

      refute has_element?(view, "[data-kind=unreadable]")
      refute has_element?(view, "[data-testid=workflow-state]", "Starts nothing")
    end

    test "the row of a workflow an event marked says Starts nothing in its pill", ctx do
      email!(ctx, "not an address")
      {_failed, _log} = with_log(fn -> heard(ctx) end)
      {:ok, list, _html} = live(log_in(build_conn_for_host(), ctx.admin), @page)
      assert unmarked(render_async(list)) =~ "Starts nothing"
    end
  end

  # As a version published before the rule about addresses: its one step sends an email.
  defp email!(ctx, to) do
    settings = %{"to" => to, "subject" => "Hello", "body" => "It is in."}

    Repo.query!(
      "UPDATE mishka_automation_versions SET definition = " <>
        "jsonb_set(definition, '{steps,0}', (definition #> '{steps,0}') || $2::jsonb) WHERE id = $1",
      [
        Ecto.UUID.dump!(ctx.workflow.live_version_id),
        %{"type" => "cms.send_email", "settings" => settings}
      ]
    )

    version = Ash.get!(MishkaAutomation.Version, ctx.workflow.live_version_id, tenant(ctx))
    assert match?({:ok, _built}, Definition.builder(version.definition)) == (to =~ "@")
  end
end
