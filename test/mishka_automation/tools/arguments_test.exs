# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.ArgumentsTest do
  @moduledoc """
  A "Use a CMS tool" step that hands its tool a name it does not take, too little, or a written value of
  the wrong kind is refused in the draft, so no publish and no sandbox try of it begins; a value the run
  gives is judged by its name alone.
  """
  # The desk's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Tools.Arguments

  @create "blog:blog_post:create"
  @update "blog:blog_post:update"
  @post %{"title" => "Mugs", "slug" => "mugs", "content" => "New mugs."}

  setup do
    MishkaAutomation.Test.BlogDesk.install!()
  end

  defp wrong(tool, args), do: tool |> Arguments.wrong(args) |> then(&(&1 && unmarked(&1)))

  describe "wrong/2" do
    test "a name the tool has no input for, with the names it has" do
      said = wrong(@update, %{"id" => Ash.UUID.generate(), "input" => %{"title" => "Mugs"}})
      assert said =~ "has no input input. It takes: id, "
      assert said =~ "title"
      refute said =~ "site_id"
    end

    test "what the tool needs and is not handed" do
      assert wrong(@create, %{"title" => "Mugs", "slug" => " "}) =~
               "is not given what it needs: slug, content"

      assert wrong("blog:blog_post:destroy", nil) =~ "is not given what it needs: id"
    end

    test "a written value its input does not take; one from the run is not judged" do
      assert wrong(@update, %{"id" => "the newest"}) =~ ~s(does not take "the newest" as id)
      assert wrong(@update, %{"id" => "{{input.id}}", "title" => "{{input.title}}"}) == nil
      assert wrong(@create, @post) == nil
    end

    test "a tool of the hub's door takes its values under `input` too" do
      assert wrong("knowledge.search", %{"input" => %{"query" => "mugs"}}) == nil
      assert wrong("knowledge.search", %{"query" => "mugs"}) == nil
      assert wrong("knowledge.search", %{}) =~ "is not given what it needs: query"

      assert wrong("knowledge.search", %{"query" => "mugs", "colour" => "red"}) =~
               ~r/has no input colour\. It takes: .*query/
    end

    test "a tool of an outside server is judged by what its schema says" do
      tool = %MishkaAutomation.Hub.Tool{
        name: "outside:crm:find",
        resource: nil,
        server_id: Ash.UUID.generate(),
        input_schema: %{
          "type" => "object",
          "properties" => %{"email" => %{"type" => "string"}},
          "required" => ["email"],
          "additionalProperties" => false
        }
      }

      assert Arguments.wrong(tool.name, %{"email" => "{{input.email}}"}, [tool]) == nil

      assert unmarked(Arguments.wrong(tool.name, %{"mail" => "a"}, [tool])) =~
               "has no input mail. It takes: email"

      open = %{tool | input_schema: Map.delete(tool.input_schema, "additionalProperties")}
      assert Arguments.wrong(tool.name, %{"email" => "a", "more" => 1}, [open]) == nil
      assert Arguments.wrong(tool.name, %{}, []) == nil
    end
  end

  describe "a draft with such a step" do
    setup do
      ctx = live_workflow(%{"type" => "manual"})
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      step = %{
        "id" => "change",
        "group" => "main",
        "type" => "cms.tool_call",
        "name" => "Change the post",
        "settings" => %{
          "tool" => @update,
          "args" => %{"id" => Ash.UUID.generate(), "input" => %{"title" => "Mugs"}}
        }
      }

      draft = %{
        "meta" => %{"name" => "Change a post"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [step]
      }

      workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)
      Map.merge(ctx, %{opts: opts, workflow: workflow, draft: draft})
    end

    test "says it on the step, is not published, and no try of it starts", ctx do
      assert [%{"step" => "change", "message" => said}] = ctx.workflow.draft_problems
      assert unmarked(said) =~ "has no input input. It takes: id, "

      assert {:error, refused} = MishkaAutomation.publish_workflow(ctx.workflow, %{}, ctx.opts)
      assert unmarked(Exception.message(refused)) =~ "has no input input"

      assert {:error, refused} =
               MishkaAutomation.start_run(
                 %{workflow_id: ctx.workflow.id, sandbox: true},
                 ctx.opts
               )

      assert unmarked(Exception.message(refused)) =~ "has no input input"
    end

    test "is published once its values are the tool's", ctx do
      args = %{"id" => Ash.UUID.generate(), "title" => "Mugs"}
      draft = put_in(ctx.draft, ["steps", Access.at(0), "settings", "args"], args)
      saved = MishkaAutomation.save_draft!(ctx.workflow, draft, ctx.opts)
      assert saved.draft_problems == []

      published = MishkaAutomation.publish_workflow!(saved, %{}, ctx.opts)
      live = MishkaAutomation.get_version!(published.live_version_id, ctx.opts)
      assert live.workflow_id == saved.id
    end
  end
end
