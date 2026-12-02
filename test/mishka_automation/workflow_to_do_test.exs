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

defmodule MishkaAutomation.WorkflowToDoTest do
  @moduledoc """
  What a draft still needs before it is published (#56): each item done or open from the draft
  and its facts, publishing from the page refused while one is open, and another extension's item
  listed.
  """
  # One test registers a plugin on a global mishka_installer event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Workflow.ToDo
  alias MishkaCmsCore.Test.Installer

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

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    opts = [actor: admin, tenant: site.id]

    workflow =
      MishkaAutomation.create_workflow!(
        %{name: "Digest", project_id: project.id, trigger_type: "manual"},
        opts
      )

    %{opts: opts, workflow: workflow}
  end

  defp draft(steps),
    do: %{
      "meta" => %{"name" => "Digest"},
      "trigger" => %{"type" => "manual"},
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

    MishkaAutomation.start_run!(%{workflow_id: workflow.id, sandbox: true}, ctx.opts)
    assert Enum.all?(items(workflow, ctx.opts), fn {_key, done} -> done end)

    assert {:ok, live} = MishkaAutomation.go_live(workflow, %{}, ctx.opts)
    assert live.state == :active and live.live_version_id
  end

  test "another extension's item is listed after Automation's, and a malformed one is dropped",
       ctx do
    Installer.register!(MishkaAutomation.Test.ToDoPlugin, ToDo.event())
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

    keys =
      ctx.workflow |> Ash.load!([:to_do], ctx.opts) |> Map.fetch!(:to_do) |> Enum.map(& &1.key)

    assert keys == ["steps", "set_up", "answers", "sandbox", "test_extension.seo"]

    workflow_id = ctx.workflow.id
    assert_receive {:listed, %{total: 5, open: 4}, %{workflow_id: ^workflow_id}}
  end
end
