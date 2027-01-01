# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.VouchCardTest do
  @moduledoc """
  The card of a step that asks because of words from outside (#390): it says so and offers "I read it, go on" beside
  "Approve", which lets the rest of that run go by its level. An ordinary card offers nothing new.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest, except: [open_browser: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.API

  require Ash.Query

  @decisions "/admin/dashboard/automation/decisions?tab=waiting&card="

  setup :serve_localhost!
  setup :automation_site
  setup :set_req_test_to_shared

  setup do
    stub_net(&Req.Test.json(&1, %{"status" => "ok"}))
  end

  defp waits!(ctx, words, level) do
    step = fn id ->
      %{
        "id" => id,
        "group" => id,
        "type" => "http",
        "name" => id,
        "settings" => %{
          "url" => "https://example.com/hook",
          "method" => "POST",
          "body" => "{{input.text}}"
        }
      }
    end

    draft = %{
      "meta" => %{"name" => "Tells"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(id <- ["one", "two"], do: %{"key" => id, "name" => id}),
      "steps" => Enum.map(["one", "two"], step),
      "pipes" => [%{"from" => "one", "to" => "two"}]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(level)

    {:ok, run} =
      API.start_run(ctx.site.id, ctx.admin, workflow.id, %{"text" => "Hi"}, words: words)

    drain()

    [card] =
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read!(opts(ctx))

    {run, card}
  end

  defp open!(ctx, card),
    do: build_conn_for_host() |> log_in(ctx.admin) |> live(@decisions <> card.id)

  defp shown!(ctx, card) do
    {:ok, view, _html} = open!(ctx, card)
    render_async(view)
    view
  end

  test "says why it asks, and one press lets the rest of the run go by its level", ctx do
    {run, card} = waits!(ctx, {:outside, "Nina"}, 4)
    view = shown!(ctx, card)

    assert view |> element("[data-testid=chosen-why]") |> render() =~
             "words that came from outside the site"

    assert has_element?(view, "[data-testid=chosen-words]")
    assert has_element?(view, "[data-testid=chosen-vouch-why]")
    assert has_element?(view, "[data-testid=phone-vouch]")

    view |> element("[data-testid=chosen-vouch]") |> render_click()
    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "a card of an ordinary step offers Approve alone", ctx do
    {_run, card} = waits!(ctx, :ours, 1)
    view = shown!(ctx, card)

    assert has_element?(view, "[data-testid=chosen-approve]")
    refute has_element?(view, "[data-testid=chosen-vouch]")
    refute has_element?(view, "[data-testid=phone-vouch]")
    refute has_element?(view, "[data-testid=chosen-words]")
  end
end
