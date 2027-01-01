# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PageIdsTest do
  @moduledoc """
  An address with an id that is empty, broken or nobody's (a cut link, a typed one, a record since
  removed) opens every page of Automation, for a site admin and a master: the page answers it as a
  record that is not there, and nothing of it reaches the server's log as an error.
  """
  # serve_localhost!/1 caches the master site for the node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomationWeb.Routes

  @root "/admin/dashboard"
  @nobodys "00000000-0000-4000-8000-000000000001"

  # Each name a page reads an id by, handed to every page at once: a page reads its own.
  @names ~w(bot by card finding focus job kind lesson machine mem owner person picked project prompt q
            receipt run source suite task template tool trace version workflow)

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{conns: %{site_admin: log_in(ctx.conn, ctx.admin), master: log_in(ctx.conn, master)}}
  end

  defp paths, do: for({:live, path, _module, _action} <- Routes.routes(:admin), do: @root <> path)

  # The pages with `id` in the path, where it can stand there, and by each name.
  defp addresses(id) do
    query = Plug.Conn.Query.encode(Map.new(@names, &{&1, id}))
    part = if is_binary(id), do: id, else: "not-an-id"

    for path <- paths(),
        part != "" or not String.contains?(path, "/:"),
        do: Regex.replace(~r{/:[a-z_]+}, path, "/" <> part) <> "?" <> query
  end

  defp said(conn, path, within \\ "main") do
    case live(conn, path) do
      {:ok, view, _html} ->
        view
        |> settled()
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(within)
        |> LazyHTML.text()
        |> unmarked()

      {:error, {kind, %{to: to}}} when kind in [:redirect, :live_redirect] ->
        "goes to " <> to
    end
  end

  for who <- [:site_admin, :master],
      {kind, id} <- [
        empty: "",
        broken: "not-an-id",
        nobodys: @nobodys,
        "over long": String.duplicate("x", 300),
        "a list": ["not-an-id"],
        "a nested value": Macro.escape(%{"a" => "not-an-id"})
      ] do
    test "every page opens with an id that is #{kind}: #{who}", ctx do
      wrong =
        for path <- addresses(unquote(id)),
            {said, log} = with_log(fn -> said(ctx.conns[unquote(who)], path) end),
            log != "" or said =~ "goes to /auth",
            do: {path, String.slice(log, 0, 400)}

      assert wrong == []
    end
  end

  defp card!(ctx) do
    step = %{
      "id" => "ask",
      "type" => "question",
      "name" => "Ask",
      "settings" => %{
        "prompt" => "Send the May letter?",
        "answered_by" => ["role:publisher"],
        "form" => %{"fields" => [%{"name" => "why", "type" => "string", "label" => "Why"}]}
      }
    }

    draft = %{
      "meta" => %{"name" => "Letter"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Main"}],
      "steps" => [Map.put(step, "group", "g")]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    Enum.find(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))
  end

  test "a card that is not there looks the same with no id, a broken one, nobody's and another site's",
       ctx do
    own = card!(ctx)
    foreign = card!(automation_site(%{}))

    page =
      &said(ctx.conns.site_admin, @root <> "/automation/decisions?" <> URI.encode_query(card: &1))

    assert [missing] = ["", "not-an-id", @nobodys, foreign.id] |> Enum.map(page) |> Enum.uniq()
    refute page.(own.id) == missing
  end

  test "a list kept to a broken id is empty, never the whole list", ctx do
    card!(ctx)

    for path <- ["/automation/runs", "/automation/workflows"], conn <- Map.values(ctx.conns) do
      assert said(conn, @root <> path) =~ "Letter"
      refute said(conn, @root <> path <> "?project=not-an-id") =~ "Letter"
    end
  end

  test "the findings kept to one workflow say its name, to a master too", ctx do
    %{workflow_id: id} = MishkaAutomation.get_run!(card!(ctx).run_id, opts(ctx))

    # The browser keeps the part after the # for itself.
    path = id |> Routes.findings_path() |> String.replace_suffix("#checks-tabs", "")

    for conn <- Map.values(ctx.conns),
        do: assert(said(conn, path, "#findings") =~ "Workflow: Letter")
  end
end
