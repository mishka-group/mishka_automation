# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.TypedKeysTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Workflow.TypedKeys

  @url "https://example.com"

  defp draft(headers) do
    call = %{
      "id" => "call",
      "group" => "main",
      "type" => "http",
      "name" => "Call it",
      "settings" => %{"url" => @url, "headers" => headers}
    }

    %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [call]
    }
  end

  describe "left_out/2" do
    test "takes out a header named like a key or holding one, and names the first" do
      for {name, value} <- [
            {"Authorization", "word"},
            {"x-api-key", "word"},
            {"Cookie", "a=b"},
            {"x-note", "Bearer word"}
          ] do
        assert TypedKeys.left_out(%{name => value, "accept" => "text/plain"}, nil) ==
                 {%{"accept" => "text/plain"}, name}
      end
    end

    test "leaves a plain header, a value the run fills in and what was held before" do
      for headers <- [
            nil,
            %{"accept" => "text/plain"},
            %{"x-note" => "Bearer {{input.word}}"},
            ~s({"accept": "text/pl)
          ],
          do: assert(TypedKeys.left_out(headers, nil) == {headers, nil})

      held = %{"Authorization" => "word"}
      assert TypedKeys.left_out(held, held) == {held, nil}
      assert TypedKeys.left_out(%{"Authorization" => "other"}, held) == {%{}, "Authorization"}
    end

    test "reads headers that are half typed as text" do
      held = %{"accept" => "text/plain"}

      assert TypedKeys.left_out(~s({"Authorization": "wo), held) == {held, "Authorization"}
      assert TypedKeys.left_out(~s({"x-note": "Bearer wo), nil) == {nil, "x-note"}
    end
  end

  describe "a draft" do
    setup do
      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      opts = [actor: admin, tenant: site.id]
      project = create_project!(%{name: "Content"}, opts)
      plain = draft(%{"accept" => "text/plain"})
      workflow = create_workflow!(%{name: "Call", project_id: project.id, draft: plain}, opts)

      %{opts: opts, project: project, workflow: workflow}
    end

    @keyed %{"Authorization" => "made-up-word"}

    defp refused!(result) do
      assert {:error, error} = result
      said = error |> Exception.message() |> unmarked()
      assert said =~ ~s(Step "Call it": The header "Authorization" carries a secret)
      refute said =~ "made-up-word"
    end

    test "that holds a key starts, is saved and is kept under a name nowhere", ctx do
      refused!(
        MishkaAutomation.create_workflow(
          %{name: "New", project_id: ctx.project.id, draft: draft(@keyed)},
          ctx.opts
        )
      )

      refused!(MishkaAutomation.save_draft(ctx.workflow, draft(@keyed), ctx.opts))

      named = %{workflow_id: ctx.workflow.id, name: "Mine"}
      refused!(MishkaAutomation.save_draft_as(Map.put(named, :draft, draft(@keyed)), ctx.opts))
    end

    test "that held one before is saved again, and is not copied", ctx do
      workflow = Ash.Seed.update!(ctx.workflow, %{draft: draft(@keyed)})

      assert {:ok, saved} =
               MishkaAutomation.save_draft(
                 workflow,
                 put_in(draft(@keyed), ["meta"], %{"name" => "Other"}),
                 ctx.opts
               )

      assert Enum.any?(saved.draft_problems, &(unmarked(&1["message"]) =~ "carries a secret"))

      refused!(MishkaAutomation.duplicate_workflow(workflow.id, ctx.opts))
    end
  end
end
