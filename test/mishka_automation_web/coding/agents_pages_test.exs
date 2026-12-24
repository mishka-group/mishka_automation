# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.AgentsPagesTest do
  @moduledoc """
  The three pages of the coding agents (#40, #70, #71) as far as they go today: who may open each,
  that a part that is not built says so, and what a site that switched them off sees.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomationWeb.Routes

  @agents "admin:dashboard:automation:agents"

  defp as(ctx, permissions) do
    permissions
    |> create_user_with_permissions!(site_id: ctx.site.id)
    |> then(&log_in(build_conn_for_host(), &1))
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp paths,
    do: [
      Routes.agents_path(),
      Routes.coding_job_path(Ash.UUID.generate()),
      Routes.machine_path("desk")
    ]

  test "the list says which parts are not built, and which agents there are", ctx do
    view = ctx |> as([@agents]) |> open(Routes.agents_path())
    _read = render_async(view)

    later =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=later]")
      |> Enum.flat_map(&LazyHTML.attribute(&1, "data-testid"))

    assert later == ~w(coding-way-later agents-later-templates)
    assert has_element?(view, "[data-way=pull] [data-testid=coding-way-copy]")
    refute has_element?(view, "[data-way=runner] [data-testid=coding-way-copy]")

    refute has_element?(view, "[data-testid=agents-pair]"), "a reader pairs nothing"

    for agent <- ~w(claude_code codex opencode),
        do: assert(has_element?(view, "[data-testid=coding-agent][data-agent=#{agent}]"))

    for agent <- ~w(codex opencode),
        do: assert(has_element?(view, "[data-agent=#{agent}] [data-testid=coding-agent-push]"))
  end

  test "an address that names nothing says so, with the way back", ctx do
    conn = as(ctx, [@agents])
    [_list, job, machine] = paths()

    for {path, testid} <- [{job, "agent-job-not-here"}, {machine, "agent-machine-not-here"}] do
      view = open(conn, path)
      assert has_element?(view, "[data-testid=#{testid}]")
      assert has_element?(view, "[data-testid=#{testid}-back][href='#{Routes.agents_path()}']")
    end
  end

  test "all three open with the permission of the coding agents and no other", ctx do
    for permission <- [@agents, @agents <> ":write"],
        path <- paths(),
        do: assert({:ok, _view, _html} = ctx |> as([permission]) |> live(path))

    other = as(ctx, ["admin:dashboard:automation:workflow"])
    for path <- paths(), do: assert({:error, {_redirect, _to}} = live(other, path))
  end

  test "a site that switched them off sees that alone, and the way to switch them on", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    {:ok, _off} = Installed.set(admin, ctx.site.id, Coding.plugin(), false)
    conn = as(ctx, [@agents])

    for path <- paths() do
      view = open(conn, path)
      assert has_element?(view, "[data-testid=agents-off]")
      refute has_element?(view, "[data-role=later]")
      refute has_element?(view, "[data-testid$=-not-here]")
    end

    assert conn
           |> open(Routes.agents_path())
           |> has_element?(
             "[data-testid=agents-off-open][href='#{Routes.plugin_path(Coding.plugin())}']"
           )
  end

  test "Coding agents is one entry of the menu, and the other two keep it marked" do
    %{items: items} = MishkaInstaller.Event.Hook.call("sidebar:menus", %{items: []})

    assert [
             %{key: "automation.agents", nav: true, parent: "automation"},
             %{key: "automation.agents.job", nav: false},
             %{key: "automation.agents.machine", nav: false}
           ] =
             Enum.filter(
               items,
               &(&1.key == "automation.agents" or &1.mark == "automation.agents")
             )
  end
end
