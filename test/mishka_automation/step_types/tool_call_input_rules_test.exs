# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.ToolCallInputRulesTest do
  @moduledoc """
  "Use a CMS tool" asks the rules with its input, as the hub's door does
  (`MishkaAutomation.Hub.Rules.called/6`): the blog's create and update that publish ask a person
  and a draft runs alone; the test ledger's rules, and a plugin's that says Never or keeps a value for
  a person, hold for each item of a loop, a run started again, a card whose values changed and a call
  that names another site.
  """
  # The extensions' stand-ins are the node's; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Hub.{Rule, Rules}
  alias MishkaAutomation.{Run, Wait}
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubLedgerOperations}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.{Actions, Operation}

  @create "blog:blog_post:create"
  @update "blog:blog_post:update"
  @entry_create "hub_ledger:entry:create"
  @entry_update "hub_ledger:entry:update"

  defmodule Kept do
    @moduledoc "A plugin's rules about an entry's status, the ones the test set."
    use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 50}

    def set(rules), do: :persistent_term.put(__MODULE__, rules)

    @impl true
    def call(%{rules: rules, site_id: site_id} = data) do
      own =
        for {cap, status, site} <- :persistent_term.get(__MODULE__, []),
            site in [:any, site_id],
            do: %{
              tool: "hub_ledger:entry:*",
              cap: cap,
              when: %{"status" => [status]},
              line: "Closing the books"
            }

      {:reply, %{data | rules: rules ++ own}}
    end
  end

  setup do
    BlogDesk.install!()
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
  end

  defp ledger!(ctx) do
    :ok = plug_in(Actions.event(), HubLedgerActions)

    Entry
    |> Ash.Changeset.for_create(:create, %{title: "Mine"},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp kept!(rules) do
    Kept.set(rules)
    on_exit(fn -> :persistent_term.erase(Kept) end)
    :ok = plug_in("hub:rules", Kept)
  end

  defp entry(id), do: Ash.get!(Entry, id, action: :master_read, authorize?: false)

  defp step(tool, args),
    do: %{
      "id" => "use",
      "group" => "g",
      "type" => "cms.tool_call",
      "name" => "Use",
      "retry" => %{"max_attempts" => 1},
      "settings" => %{"tool" => tool, "args" => args}
    }

  defp run!(ctx, tool, args, input \\ %{}, more \\ []) do
    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [Map.merge(%{"key" => "g", "name" => "g"}, more[:group] || %{})],
      "steps" => [step(tool, args)]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(more[:level] || 4)

    # What stops a tool also holds a publish, so it comes once the workflow is live.
    if then = more[:once_live], do: then.()

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    read!(ctx, run)
  end

  defp read!(ctx, run), do: Ash.get!(Run, run.id, opts(ctx))

  defp why(ctx, run) do
    [step_run] = step_runs(run, opts(ctx))
    step_run.error
  end

  defp cards(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision and state == :open)
    |> Ash.read!(opts(ctx))
  end

  defp answer!(ctx, run, answer) do
    [card] = cards(ctx, run)
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => "So."}, opts(ctx))
    drain()
    read!(ctx, run)
  end

  defp post(status),
    do: %{"title" => "Mugs", "slug" => "mugs", "content" => "<p>New.</p>", "status" => status}

  describe "the blog's rule" do
    test "a post made published asks a person, and is made once they say yes", ctx do
      run = run!(ctx, @create, post("published"))
      assert run.state == :waiting
      assert BlogDesk.posts(ctx.site.id) == []

      assert answer!(ctx, run, "approved").state == :succeeded
      assert [%{status: :published}] = BlogDesk.posts(ctx.site.id)
    end

    test "a draft, and one that leaves the status out, are made at once", ctx do
      assert run!(ctx, @create, post("draft")).state == :succeeded
      left_out = "draft" |> post() |> Map.drop(["status"]) |> Map.put("slug", "cups")
      assert run!(ctx, @create, left_out).state == :succeeded
      assert Enum.map(BlogDesk.posts(ctx.site.id), & &1.status) == [:draft, :draft]
    end

    test "a change that publishes asks, one that fixes the text runs alone", ctx do
      post = BlogDesk.post!(ctx.site.id, %{title: "Mugs", status: :draft})

      assert run!(ctx, @update, %{"id" => post.id, "title" => "Cups"}).state == :succeeded

      input = %{"to" => "published"}
      run = run!(ctx, @update, %{"id" => post.id, "status" => "{{input.to}}"}, input)
      assert run.state == :waiting
      assert [%{title: "Cups", status: :draft}] = BlogDesk.posts(ctx.site.id)
    end

    test "a published post's words ask, and so does setting it back to a draft", ctx do
      post = BlogDesk.post!(ctx.site.id, %{title: "Mugs", status: :published})

      for change <- [%{"title" => "Cups"}, %{"status" => "draft"}] do
        run = run!(ctx, @update, Map.put(change, "id", post.id))
        assert run.state == :waiting
        assert [%{title: "Mugs", status: :published}] = BlogDesk.posts(ctx.site.id)
      end

      run = run!(ctx, @update, %{"id" => post.id, "title" => "Cups"})
      assert answer!(ctx, run, "approved").state == :succeeded
      assert [%{title: "Cups", status: :published}] = BlogDesk.posts(ctx.site.id)
    end

    test "each item of a loop asks for itself", ctx do
      items = [
        %{"slug" => "a", "to" => "published"},
        %{"slug" => "b", "to" => "draft"},
        %{"slug" => "c", "to" => "scheduled"}
      ]

      args = %{post("{{item.to}}") | "slug" => "{{item.slug}}"}
      group = %{"mode" => "for_each", "rules" => %{"items" => "input.items", "join" => "all"}}
      run = run!(ctx, @create, args, %{"items" => items}, group: group)

      assert run.state == :waiting
      assert [%{slug: "b", status: :draft}] = BlogDesk.posts(ctx.site.id)
      assert length(cards(ctx, run)) == 2
    end

    @tag :capture_log
    test "a run that failed after the yes and is run again asks again", ctx do
      %{id: id} = BlogDesk.post!(ctx.site.id, %{title: "Mugs"})
      run = run!(ctx, @create, post("published"))
      failed = answer!(ctx, run, "approved")
      assert failed.state == :failed

      again = MishkaAutomation.start_run_from!(failed.id, %{}, opts(ctx))
      drain()

      assert read!(ctx, again).state == :waiting
      assert [%{id: ^id}] = BlogDesk.posts(ctx.site.id)
    end

    test "in the sandbox it is written down and nothing is made", ctx do
      draft = %{
        "meta" => %{"name" => "Use a tool"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [step(@create, post("published"))]
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
      drain()

      assert read!(ctx, run).state == :succeeded
      assert BlogDesk.posts(ctx.site.id) == []
    end
  end

  describe "the rules of another extension" do
    test "a value as it will be saved falls under its rule, however it was written", ctx do
      entry = ledger!(ctx)

      for status <- ["final", " final "] do
        run = run!(ctx, @entry_update, %{"id" => entry.id, "status" => status})
        assert run.state == :waiting
      end

      assert run!(ctx, @entry_update, %{"id" => entry.id, "status" => "open"}).state == :succeeded
      assert entry(entry.id).status == "open"
    end

    test "hold for a tool its extension wrote by hand too: asks, and a person's stays one", ctx do
      entry = ledger!(ctx)
      :ok = plug_in(Operation.event(), HubLedgerOperations)

      assert run!(ctx, @entry_update, %{"id" => entry.id, "status" => "final"}).state == :waiting

      destroy = "hub_ledger:entry:destroy"
      assert %Rule{cap: :person} = ToolCall.stands(Tools.of(destroy), ctx.site.id, ctx.admin)
      refused = assert_raise Ash.Error.Invalid, fn -> run!(ctx, destroy, %{"id" => entry.id}) end
      assert Exception.message(refused) =~ "Only a person may use its tool"
    end

    @tag :capture_log
    test "Never and a person's refuse the value they name, at every level, with no card", ctx do
      entry = ledger!(ctx)
      rules = [{:never, "void", :any}, {:person, "closed", :any}]
      kept!([])

      for {status, why} <- [
            {"void", "never runs from a workflow"},
            {"closed", "Closing the books"}
          ],
          level <- [4, 1] do
        args = %{"id" => entry.id, "status" => status}
        Kept.set([])

        run =
          run!(ctx, @entry_update, args, %{}, level: level, once_live: fn -> Kept.set(rules) end)

        assert run.state == :failed
        assert why(ctx, run) =~ why
        assert cards(ctx, run) == []
      end

      assert entry(entry.id).status == "draft"
    end

    test "after the card the values are asked again, as they are then", ctx do
      ledger!(ctx)
      tool = Tools.of(@entry_create)
      context = %{site_id: ctx.site.id, actor: ctx.admin, data: %{}}

      {:ok, settings} =
        ToolCall.Settings.builder(%{
          "tool" => tool.name,
          "args" => %{"title" => "One", "status" => "{{input.to}}"}
        })

      now = &ToolCall.run(%{settings: settings, input: %{"input" => %{"to" => &1}}}, &2)
      kept!([{:ask, "final", :any}, {:person, "closed", :any}])

      assert {:ok, %{wait: %{decision: %{handed: mark}}}} = now.("final", context)
      approved = Map.put(context, :resume, %{"answer" => "approved", "handed" => mark})

      assert {:error, %{message: refused}} = now.("closed", approved)
      assert refused =~ "Closing the books"
      assert {:ok, %{wait: %{decision: _again}}} = now.("open", approved)

      # The yes to the level's own card is one yes for both, never for a value no yes lets through.
      assert {:error, %{message: _refused}} = now.("closed", Map.put(context, :let, mark))
      assert {:ok, %{outcome: "ok"}} = now.("final", Map.put(context, :let, mark))
    end

    test "a site the values name has its rules asked too", ctx do
      ledger!(ctx)
      other = create_site!()
      kept!([{:never, "final", other.id}])
      tool = Tools.of(@entry_create)
      args = %{"title" => "One", "status" => "final"}
      stands = &ToolCall.stands(tool, ctx.site.id, ctx.admin, &1)

      assert %Rule{cap: :alone} = stands.(args)
      assert %Rule{cap: :never} = stands.(Map.put(args, "site_id", other.id))
      assert %Rule{cap: :alone} = stands.(Map.put(args, "site_id", ctx.site.id))
    end
  end

  test "what a rule says of a step is known before a run: by the value written, or perhaps",
       ctx do
    tool = Tools.of(@create)
    says = &ToolCall.by_input(tool, ctx.site.id, ctx.admin, &1)

    assert {:now, %Rule{cap: :ask}} = says.(post("published"))
    assert {:may, %Rule{cap: :ask}, ["status"]} = says.(post("{{input.to}}"))
    assert says.(post("draft")) == nil
    assert says.(%{"title" => "{{input.title}}"}) == nil
    assert says.(nil) == nil

    changes = &ToolCall.by_input(Tools.of(@update), ctx.site.id, ctx.admin, &1)
    id = "{{input.id}}"
    assert {:now, %Rule{cap: :ask}} = changes.(%{"id" => id, "status" => "published"})

    assert {:may, %Rule{cap: :ask}, ["status"]} =
             changes.(%{"id" => id, "status" => "{{input.to}}"})

    assert {:record, %Rule{cap: :ask}} = changes.(%{"id" => id, "title" => "Cups"})
  end

  test "the shared question is no query", ctx do
    tool = Tools.of(@create)
    asker = {:workflow, ctx.admin}
    verdict = ctx.site.id |> Rules.of(asker) |> Rules.verdict(tool, asker)

    {rule, read} =
      queries(fn -> Rules.called(verdict, tool, post("published"), asker, [ctx.site.id]) end)

    assert rule.cap == :ask
    assert read == []
  end
end
