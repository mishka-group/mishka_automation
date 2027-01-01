# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.RunnerDownloadTest do
  @moduledoc """
  How a person gets the runner (#24): while none is released the pages say so and show no command for it; a
  released one is downloaded, checked, paired and started from the window, and put over an older one.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.{Download, Hello}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Test.Text

  @later "download is not released yet"

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)

    people = for user <- [admin, master], do: log_in(build_conn_for_host(), user)
    %{admin: admin, project: project, people: people}
  end

  defp released!(version) do
    before = Application.get_env(:mishka_automation, :runner_release)
    Application.put_env(:mishka_automation, :runner_release, version)
    on_exit(fn -> Application.put_env(:mishka_automation, :runner_release, before) end)
  end

  defp waiting!(ctx, kind) do
    [
      kind: kind,
      name: "Rack #{System.unique_integer([:positive])}",
      project_ids: [ctx.project.id]
    ]
    |> Keyword.merge(actor: ctx.admin, tenant: ctx.site.id)
    |> coding_machine()
    |> generate()
    |> Ash.Changeset.for_update(:burn, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()
  end

  defp open(conn, machine) do
    {:ok, view, _html} = live(conn, Routes.machine_path(machine.id))
    _read = render_async(view)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp drawer(view, id), do: view |> element("##{id}") |> render() |> LazyHTML.from_fragment()

  defp steps(drawer),
    do: drawer |> LazyHTML.query("[data-step]") |> LazyHTML.attribute("data-step")

  defp copied(drawer, id),
    do: drawer |> LazyHTML.query("##{id}") |> LazyHTML.attribute("data-copy") |> List.first()

  test "without a release the window says so and shows only how to pair", ctx do
    released!(nil)

    for {conn, kind} <- Enum.zip(ctx.people, [:runner, :server]) do
      view = open(conn, waiting!(ctx, kind))
      press(view, "machine-pair")
      drawer = drawer(view, "coding-code-drawer")

      assert LazyHTML.text(drawer) =~ @later
      assert steps(drawer) == []
      assert copied(drawer, "coding-command") =~ "mishka-runner pair --site"
    end
  end

  test "a released runner is downloaded, checked, paired and started from the window", ctx do
    released!("1.2.3")
    %{get: get, unpack: unpack, guide: guide} = Download.released()

    for {conn, kind} <- Enum.zip(ctx.people, [:runner, :server]) do
      view = open(conn, waiting!(ctx, kind))
      press(view, "machine-pair")
      drawer = drawer(view, "coding-code-drawer")

      refute LazyHTML.text(drawer) =~ @later
      assert steps(drawer) == ~w(download unpack pair start)
      assert copied(drawer, "coding-download") == get
      assert copied(drawer, "coding-unpack") == unpack
      assert has_element?(view, "[data-testid=coding-guide][href='#{guide}']")

      ["mishka-runner pair" <> _site, code] =
        drawer |> copied("coding-command") |> String.split(" --code ")

      assert {:ok, _machine} = Machines.pair_runner(ctx.site.id, "192.0.2.7", code, hello())
      _read = render_async(view)

      assert view |> drawer("coding-code-drawer") |> steps() == ["start"]
      refute render(view) =~ code
    end
  end

  defp hello do
    {:ok, hello} = Hello.builder(%{"version" => "0.0.1", "boxes" => ["container"]})
    hello
  end

  test "an old runner has the way to the new one once there is a release", ctx do
    released!(nil)
    machine = ctx |> ready_machine!(name: "Rack") |> Ash.Seed.update!(%{version: "0.0.1-dev"})

    for conn <- ctx.people do
      view = open(conn, machine)
      assert has_element?(view, "[data-testid=machine-banner]", "older than this site needs")
      refute has_element?(view, "[data-testid=machine-banner-act]")
    end

    released!("1.2.3")

    for conn <- ctx.people do
      view = open(conn, machine)
      press(view, "machine-banner-act")
      drawer = drawer(view, "machine-runner-drawer")

      assert drawer |> LazyHTML.text() |> Text.unmarked() =~ "It has the runner 0.0.1-dev now."
      assert steps(drawer) == ~w(download unpack again)
      assert copied(drawer, "new-coding-start") == "mishka-runner run"
    end

    new = ctx |> ready_machine!(name: "Desk") |> then(&open(hd(ctx.people), &1))
    refute has_element?(new, "[data-testid=machine-banner]")
  end
end
