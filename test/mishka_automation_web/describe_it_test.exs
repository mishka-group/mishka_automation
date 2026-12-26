# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DescribeItTest do
  @moduledoc """
  "Describe it" in the "New workflow" form (#325): one sentence becomes a workflow whose builder opens
  on the Assistant tab and sends it once, as a site admin and as a master, and each way it says no.
  """
  # serve_localhost!/1 caches the master site, and the tab asks from the builder's page.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.{AssistantMessage, Run, Scope, Workflow}
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @form "[id^=new-workflow-form] form"
  @describe_card "input[name='form[start_with]'][value=describe]"
  @newest "[data-testid=assistant-message][data-role=assistant]:last-of-type"
  @wish "Every Monday at 9, write a short summary of last week's posts and send it to me for approval."

  setup :serve_localhost!

  setup %{site: site} = ctx do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("describe-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)
    stand_in = AI.stand_in!()
    if ctx[:model] != false, do: AI.provider!(stand_in, opts)
    on_exit(&AssistantPage.close_all/0)
    %{admin: admin, master: master, project: project, opts: opts, stand_in: stand_in}
  end

  defp new_form(person) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(person)
      |> live("/admin/dashboard/automation/workflows?new=describe")

    render_async(view)
    view
  end

  defp typed(view, answers) do
    view |> form(@form) |> render_change(%{"form" => answers})
    view |> form(@form) |> render_submit(%{"form" => answers})
    view
  end

  defp describes(ctx, name, wish),
    do: %{
      "start_with" => "describe",
      "name" => name,
      "wish" => wish,
      "project_id" => ctx.project.id
    }

  defp made(ctx, name),
    do: Workflow |> Ash.Query.filter_input(%{name: name}) |> Ash.read_one!(ctx.opts)

  # The builder of `workflow` as `person` has it open: the page itself brings its Assistant tab.
  defp builder(person, workflow) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(person) |> live(Routes.builder_path(workflow.id))

    render_async(view)
    view
  end

  # What the browser does with the hidden element that opens the tab once it is on the page.
  defp opens_assistant(view) do
    assert has_element?(view, "[data-testid=builder-opens-assistant][phx-mounted*=set_rail_tab]")
    render_hook(view, "set_rail_tab", %{"tab" => "assistant"})
    render_async(view)
    seen(view)
  end

  defp seen(view) do
    render(view)
    render(view)
    view
  end

  defp talk(ctx), do: AssistantMessage |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp applies(ctx, workflow) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "workflows-apply",
       %{
         "input" => %{
           "id" => workflow.id,
           "label" => "As asked",
           "ops" => [
             %{"op" => "add_group", "id" => "main", "name" => "Main"},
             %{
               "op" => "add_step",
               "group" => "main",
               "type" => "flow.log",
               "id" => "note",
               "name" => "Say hello",
               "settings" => %{"message" => "Hello"}
             }
           ]
         }
       }}
    )
  end

  for who <- [:admin, :master] do
    test "one sentence of a #{who} opens the builder on the Assistant tab, and is sent once",
         ctx do
      person = ctx[unquote(who)]
      view = new_form(person)
      assert has_element?(view, @describe_card <> "[checked]")

      typed(view, describes(ctx, "Monday summary", @wish))
      workflow = made(ctx, "Monday summary")
      assert %{state: :draft, level: 1} = workflow
      assert {path, _flash} = assert_redirect(view)
      assert path == Routes.builder_path(workflow.id)
      assert [%{role: :person, text: @wish, person_id: writer}] = talk(ctx)
      assert writer == person.id

      applies(ctx, workflow)
      AI.expect_call(ctx.stand_in, {:text, "It says hello now."})
      page = person |> builder(workflow) |> opens_assistant()
      assert has_element?(page, "#{@newest}[data-state=working]")

      drain()
      seen(page)
      assert has_element?(page, "#{@newest}[data-state=done]", "It says hello now.")
      assert "note" in Enum.map(session(workflow).document.nodes, & &1.id)

      again = builder(person, workflow)
      refute has_element?(again, "[data-testid=builder-opens-assistant]")
      render_hook(again, "set_rail_tab", %{"tab" => "assistant"})
      render_async(again)
      seen(again)
      assert [_said, _answer] = talk(ctx)
      assert has_element?(again, "[data-testid=assistant-message]", unmarked(@wish))

      # The assistant published nothing: the person does, and tries it.
      stored = Ash.get!(Workflow, workflow.id, action: :read_any, actor: person)
      assert stored.state == :draft
      assert {:ok, %{state: :active}} = Scope.update(stored, :publish, %{}, person)

      %{id: run_id} =
        start_run!(%{workflow_id: workflow.id, sandbox: true, input: %{}}, ctx.opts)

      drain()
      run = Ash.get!(Run, run_id, ctx.opts)
      assert run.state == :succeeded, inspect(run.error)
      assert Map.keys(run.data["steps"]) == ["note"]
    end
  end

  test "the sentence also says what the workflow does, until the person says it in their own words",
       ctx do
    view = new_form(ctx.admin)
    does = "#{@form} textarea[name='form[description]']"

    types = fn field, answers ->
      view
      |> form(@form)
      |> render_change(%{"form" => answers, "_target" => ["form", field]})
    end

    answers = describes(ctx, "Follows", "When a post is published")
    types.("wish", answers)
    assert has_element?(view, does, "When a post is published")

    types.("wish", %{answers | "wish" => "When a post is published,\n ask me first."})
    assert has_element?(view, does, "When a post is published, ask me first.")

    types.("description", Map.put(answers, "description", "Asks me."))
    types.("wish", Map.merge(answers, %{"wish" => @wish, "description" => "Asks me."}))
    assert has_element?(view, does, "Asks me.")
    refute has_element?(view, does, "Every Monday")
  end

  test "a long sentence is cut at the field's limit after a word, and no key stays in it", ctx do
    key = "sk-" <> String.duplicate("a1B2", 12)
    long = "Tell #{key} " <> String.duplicate("all the readers ", 30)
    ctx.admin |> new_form() |> typed(describes(ctx, "Long", long))

    said = made(ctx, "Long").draft["meta"]["description"]
    assert String.length(said) <= 200
    assert said =~ ~r/ (all|the|readers)…$/
    refute said =~ key
  end

  test "an unclear sentence gets one question back, and the draft stays as it is", ctx do
    ctx.admin |> new_form() |> typed(describes(ctx, "Unclear", "Tell the team about it."))
    workflow = made(ctx, "Unclear")
    AI.expect_call(ctx.stand_in, {:text, "Which channel do you mean?"})
    page = ctx.admin |> builder(workflow) |> opens_assistant()
    before = session(workflow).document.nodes
    drain()
    seen(page)
    assert has_element?(page, "#{@newest}[data-state=asks] form label", "Your answer")
    assert session(workflow).document.nodes == before
  end

  test "a sentence is needed, and one too short or too long is refused beside the field", ctx do
    for wish <- ["", "Do it.", String.duplicate("a", 1_001)] do
      view = ctx.admin |> new_form() |> typed(describes(ctx, "Refused", wish))
      assert has_element?(view, @form)
    end

    view = ctx.admin |> new_form() |> typed(describes(ctx, "Refused", "Do it."))
    assert unmarked(render(view)) =~ "Say it in one or two sentences."
    assert made(ctx, "Refused") == nil
    assert talk(ctx) == []
  end

  test "another person who opens the workflow sees the sentence and does not send it", ctx do
    ctx.admin |> new_form() |> typed(describes(ctx, "Not theirs", @wish))
    workflow = made(ctx, "Not theirs")
    page = builder(ctx.master, workflow)
    refute has_element?(page, "[data-testid=builder-opens-assistant]")
    render_hook(page, "set_rail_tab", %{"tab" => "assistant"})
    render_async(page)
    seen(page)
    assert has_element?(page, "[data-testid=assistant-message]", unmarked(@wish))
    assert [%{role: :person}] = talk(ctx)
  end

  test "the hub keeps no sentence of an agent as a person's", ctx do
    params = %{
      name: "By an agent",
      project_id: ctx.project.id,
      start_with: "describe",
      wish: @wish
    }

    Workflow
    |> Ash.Changeset.for_create(:create, params,
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: %{shared: %{hub: %{client_id: "outside"}}}
    )
    |> Ash.create()

    assert talk(ctx) == []
  end

  @tag model: false
  test "with no model the form says so with the way on, keeps nothing, and Start empty stays",
       ctx do
    view = new_form(ctx.admin)

    assert has_element?(
             view,
             "[data-testid=new-workflow-nobody-drafts]",
             "has no model for the assistant"
           )

    assert has_element?(view, "[data-testid=new-workflow-nobody-drafts] a", "Set a model")

    typed(view, describes(ctx, "No model", @wish))
    assert made(ctx, "No model") == nil

    ctx.admin
    |> new_form()
    |> typed(%{"start_with" => "empty", "name" => "By hand", "project_id" => ctx.project.id})

    assert %{state: :draft} = made(ctx, "By hand")
    assert talk(ctx) == []
  end
end
