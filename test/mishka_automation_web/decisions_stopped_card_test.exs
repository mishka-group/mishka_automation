# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DecisionsStoppedCardTest do
  @moduledoc """
  The address of a card that no tab holds (#319): one whose run was stopped says so, by whom, and
  leads to the run; any other says it is not here.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]

  require Ash.Query

  alias MishkaAutomation.{People, Wait}

  @decisions "/admin/dashboard/automation/decisions?tab=waiting&card="

  setup :serve_localhost!
  setup :automation_site

  defp conn(ctx, :site_admin), do: build_conn_for_host() |> log_in(ctx.admin)

  defp conn(_ctx, :master) do
    ["admin:dashboard:*"]
    |> create_user_with_permissions!()
    |> then(&(build_conn_for_host() |> log_in(&1)))
  end

  defp asks!(ctx, prompt) do
    draft = %{
      "meta" => %{"name" => "Asks"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "g",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => prompt, "answered_by" => ["role:publisher"]}
        }
      ]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    run
  end

  defp stop!(ctx, run) do
    run.id
    |> MishkaAutomation.get_run!(opts(ctx))
    |> MishkaAutomation.cancel_run!(%{reason: "Not now"}, opts(ctx))
  end

  defp card(ctx, run),
    do:
      Wait
      |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
      |> Ash.read_one!(opts(ctx))

  defp says(view, testid, words), do: assert(text(view, testid) =~ words)
  defp never(view, testid, words), do: refute(text(view, testid) =~ words)

  defp text(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> unmarked()

  for who <- [:site_admin, :master] do
    test "the address of a card a stop closed says so, and leads to the run: #{who}", ctx do
      run = asks!(ctx, "Send it?")
      _other = asks!(ctx, "And this?")
      card = card(ctx, run)
      stop!(ctx, run)

      {:ok, view, _html} = live(conn(ctx, unquote(who)), @decisions <> card.id)
      render_async(view)
      says(view, "card-none", "run was stopped")
      if unquote(who) == :site_admin, do: says(view, "card-none", "You stopped it.")

      if unquote(who) == :master,
        do: says(view, "card-none", "Stopped by " <> People.display(ctx.admin))

      never(view, "card-none", "The deck is empty")
      assert has_element?(view, "[data-testid=card-none-run][href$='#{run.id}']", "Open the run")
    end
  end

  test "a card's address that names no card of the reader's says it is not here", ctx do
    {:ok, view, _html} = live(ctx.conn, @decisions <> Ash.UUIDv7.generate())
    render_async(view)
    says(view, "card-none", "This card is not here")
    refute has_element?(view, "[data-testid=card-none-run]")
  end

  test "another site's admin is told nothing of a stopped card", ctx do
    run = asks!(ctx, "Send it?")
    card = card(ctx, run)
    stop!(ctx, run)

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: create_site!().id)

    assert Wait
           |> Ash.Query.for_read(:deck_stopped, %{}, actor: stranger, tenant: ctx.site.id)
           |> Ash.Query.filter(id == ^card.id)
           |> Ash.read!() == []
  end
end
