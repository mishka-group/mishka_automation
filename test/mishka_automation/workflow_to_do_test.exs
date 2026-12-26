# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ToDoPlugin do
  @moduledoc false

  def call(%{items: items} = data) do
    item = %{key: "test_extension.seo", label: "Give it a page title", done: false}
    {:reply, %{data | items: items ++ [item, %{label: "no key"}]}}
  end
end

defmodule MishkaAutomation.Test.ToDoPlace do
  @moduledoc false

  def call(%{items: items} = data) do
    item = %{
      key: "test_extension.stock",
      label: "Its shop is connected",
      detail: "The shop has no address yet.",
      action: "go",
      href: "/admin/shop",
      verb: "Open the shop",
      rule: "shop_off",
      level: "warning",
      places: [%{node: "fetch", field: "url", message: "Its shop is not connected"}]
    }

    away = %{item | key: "test_extension.away", href: "//evil.example/x"}
    {:reply, %{data | items: items ++ [item, away]}}
  end
end

defmodule MishkaAutomation.WorkflowToDoTest do
  @moduledoc """
  What a draft still needs before it is published (#56): each item done or open from the draft
  and its facts, publishing from the page refused while one is open, and another extension's item
  listed.
  """
  # One test registers a plugin on a global mishka_installer event.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Workflow.ToDo

  @step %{
    "id" => "fetch",
    "group" => "main",
    "type" => "http",
    "name" => "Fetch",
    "settings" => %{"url" => "https://example.com"}
  }

  @ask %{
    "id" => "ask",
    "group" => "main",
    "type" => "approval",
    "name" => "Ask",
    "settings" => %{"prompt" => "Go?"}
  }

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    opts = [actor: admin, tenant: site.id]

    workflow =
      create_workflow!(
        %{name: "Digest", project_id: project.id, trigger_type: "manual"},
        opts
      )

    %{opts: opts, workflow: workflow}
  end

  defp draft(steps),
    do: %{
      "meta" => %{"name" => "Digest"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps
    }

  defp items(workflow, opts) do
    workflow
    |> Ash.load!([:to_do], opts)
    |> Map.fetch!(:to_do)
    |> Map.new(&{&1.key, &1.done})
  end

  test "a new draft needs a step, a set-up and a try; nobody needs to answer a card yet", ctx do
    assert items(ctx.workflow, ctx.opts) == %{
             "steps" => false,
             "set_up" => false,
             "answers" => true,
             "sandbox" => false
           }
  end

  test "a step that asks needs someone named, on the step or for the workflow", ctx do
    {:ok, asking} = MishkaAutomation.save_draft(ctx.workflow, draft([@ask]), ctx.opts)
    refute items(asking, ctx.opts)["answers"]

    named = put_in(@ask, ["settings", "answered_by"], ["role:publisher"])
    {:ok, named} = MishkaAutomation.save_draft(asking, draft([named]), ctx.opts)
    assert items(named, ctx.opts)["answers"]
  end

  test "publishing from the page is refused until every item is done", ctx do
    {:ok, workflow} = MishkaAutomation.save_draft(ctx.workflow, draft([@step]), ctx.opts)
    assert %{"steps" => true, "set_up" => true, "sandbox" => false} = items(workflow, ctx.opts)

    assert {:error, error} = MishkaAutomation.go_live(workflow, %{}, ctx.opts)
    assert Exception.message(error) =~ "Finish the open things first"

    start_run!(%{workflow_id: workflow.id, sandbox: true}, ctx.opts)
    assert Enum.all?(items(workflow, ctx.opts), fn {_key, done} -> done end)

    assert {:ok, live} = MishkaAutomation.go_live(workflow, %{}, ctx.opts)
    assert live.state == :active and live.live_version_id
  end

  test "another extension's item is listed after Automation's, and a malformed one is dropped",
       ctx do
    plug_in(ToDo.event(), MishkaAutomation.Test.ToDoPlugin)
    test_pid = self()
    handler = "to-do-#{inspect(test_pid)}"

    :telemetry.attach(
      handler,
      ToDo.listed_event(),
      fn _event, measures, meta, _config ->
        send(test_pid, {:listed, measures, meta})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    {workflow, log} = with_log(fn -> Ash.load!(ctx.workflow, [:to_do], ctx.opts) end)
    keys = Enum.map(workflow.to_do, & &1.key)

    assert keys == ["steps", "set_up", "answers", "sandbox", "test_extension.seo"]
    assert log =~ "dropped a malformed to-do item of a workflow: (it has no key)"
    refute log =~ "no key\""

    workflow_id = ctx.workflow.id
    assert_receive {:listed, %{total: 5, open: 4}, %{workflow_id: ^workflow_id}}
  end

  test "an item says why, links to its own page and is pinned on its step, holding the publish only",
       ctx do
    plug_in(ToDo.event(), MishkaAutomation.Test.ToDoPlace)

    {workflow, log} = with_log(fn -> Ash.load!(ctx.workflow, [:to_do], ctx.opts) end)
    item = Enum.find(workflow.to_do, &(&1.key == "test_extension.stock"))

    assert {item.detail, item.href} == {"The shop has no address yet.", "/admin/shop"}
    refute Enum.any?(workflow.to_do, &(&1.key == "test_extension.away"))
    assert log =~ "dropped a malformed to-do item", "an address of another site is no link"

    with_log(fn ->
      found =
        [@step]
        |> draft()
        |> Publishing.findings(%{id: ctx.workflow.id, site_id: ctx.site.id})
        |> Enum.find(&(&1.rule == "shop_off"))

      assert %{level: :warning, node: "fetch", field: "url"} = found
      assert found.message == "Its shop is not connected"
      assert found.detail == "The shop has no address yet."
      assert Publishing.holds?(found)
      refute Publishing.holds?(%{level: :warning, rule: "shop_off"})
    end)
  end
end
