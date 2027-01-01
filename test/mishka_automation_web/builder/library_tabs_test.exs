# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.LibraryTabsTest.Shelf do
  @moduledoc "One tab's body on the session `token`, with the toasts it asks the page for."
  use Phoenix.LiveView

  alias MishkaAutomationWeb.AI.Library
  alias MishkaCmsBuilder.DocumentSession

  @impl true
  def mount(_params, %{"token" => token, "viewer" => viewer, "kind" => kind}, socket) do
    {:ok,
     socket
     |> assign(token: token, current_user: viewer, kind: kind)
     |> assign(selection: nil, editable?: true, overlay: %{}, said: nil, query: "")
     |> assign(:session, elem(DocumentSession.fetch(token), 1))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <p id="said">{@said}</p>
    <Library.tools :if={@kind == :tools} {body(assigns)} />
    <Library.skills :if={@kind == :skills} {body(assigns)} />
    """
  end

  defp body(assigns),
    do: %{
      session: %{assigns.session | selection: assigns.selection},
      current_user: assigns.current_user,
      overlay: assigns.overlay,
      editable?: assigns.editable?,
      query: assigns.query,
      search_target: nil
    }

  # The Library's table in the editor: it keeps the words and hands them back.
  @impl true
  def handle_event("filter", %{"search" => words}, socket),
    do: {:noreply, assign(socket, :query, words)}

  @impl true
  def handle_info({:kind_flash, _kind, said, _undo}, socket), do: heard(socket, said)
  def handle_info({:kind_flash, _kind, said}, socket), do: heard(socket, said)
  def handle_info({:put, assigns}, socket), do: {:noreply, assign(socket, assigns)}

  defp heard(socket, said) do
    new_socket =
      socket |> assign(:said, said) |> update(:session, &elem(DocumentSession.fetch(&1.token), 1))

    {:noreply, new_socket}
  end
end

defmodule MishkaAutomationWeb.Builder.LibraryTabsTest do
  @moduledoc """
  The Tools and Skills tabs of the builder's Library (#284, `MishkaAutomationWeb.AI.Library`).

  Their body is tested on an open session in a small page of its own (`Shelf`): what a press gives,
  what is marked, and why a press gives nothing. The tabs themselves are tested in the editor.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Builder.Shelf, as: Entries
  alias MishkaAutomationWeb.Builder.LibraryTabsTest.Shelf
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("library-tabs-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{people: [master, admin], project: project, opts: opts}
  end

  defp workflow!(ctx, agent \\ %{}) do
    step = fn id, type, settings ->
      %{"id" => id, "group" => "main", "type" => type, "name" => id, "settings" => settings}
    end

    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        step.("Desk", "ai.agent", Map.merge(%{"prompt" => "Tidy the drafts"}, agent)),
        step.("Write", "ai.generate", %{"prompt" => "Write about it"}),
        step.("Wait", "delay", %{"seconds" => 5}),
        step.("Hand", "agent.session", %{"task" => "Name a city"})
      ]
    }

    create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
  end

  defp editor(person, workflow) do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(person) |> live(Routes.builder_path(workflow.id))

    render_async(view)
    view
  end

  # The tab's body on the session a person's editor of `workflow` holds open.
  defp shelf(person, workflow, kind) do
    editor(person, workflow)

    {:ok, view, _html} =
      live_isolated(build_conn(), Shelf,
        session: %{"token" => session(workflow).token, "viewer" => person, "kind" => kind}
      )

    render_async(view)
    view
  end

  defp choose(view, step), do: change(view, selection: step && {:node, step})

  defp change(view, assigns) do
    send(view.pid, {:put, assigns})
    render(view)
    view
  end

  defp press(view, name) do
    view |> element("[data-testid=ai-library-entry][data-name='#{name}']") |> render_click()
    view
  end

  defp search(view, words) do
    view |> element("[data-testid^=ai-library-] form") |> render_change(%{"search" => words})
    view
  end

  defp names(view, selector \\ "[data-testid=ai-library-entry]") do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute("data-name")
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.split()
    |> Enum.join(" ")
  end

  defp settings(workflow, step) do
    {:ok, session} = DocumentSession.fetch(session(workflow).token)
    MishkaCmsBuilder.Graph.get(session.document, step).data["settings"]
  end

  # A tool that asks first when it is added and one that does not, both free to give, of those a
  # site admin is offered (a master is offered more).
  defp two_tools(ctx) do
    tools = Entries.read(:tools, ctx.site.id, List.last(ctx.people))
    free = Enum.reject(tools, &(&1.held in [:never, :person]))
    {asks, alone} = Enum.split_with(free, &Entries.asks_first?/1)
    {hd(asks).name, hd(alone).name}
  end

  describe "the body" do
    test "gives a tool to the chosen agent, marks it, and undo takes it back, for both", ctx do
      {asks, alone} = two_tools(ctx)

      for person <- ctx.people do
        workflow = workflow!(ctx)
        view = person |> shelf(workflow, :tools) |> choose("Desk")
        assert text(view, "[data-testid=ai-library-hint]") == ~s(Press one to give it to "Desk".)

        view |> search(alone) |> press(alone)
        assert text(view, "#said") == ~s("#{alone}" was given to "Desk".)
        assert alone in names(view, "[data-given=true]")

        view |> search(asks) |> press(asks)

        assert %{"tools" => [^alone, ^asks], "ask_before" => [^asks], "prompt" => "Tidy" <> _} =
                 settings(workflow, "Desk")

        press(view, asks)
        assert text(view, "#said") == ~s("Desk" already has "#{asks}".)
        assert settings(workflow, "Desk")["tools"] == [alone, asks]

        {:ok, _session} = DocumentSession.undo(session(workflow).token)
        assert settings(workflow, "Desk")["tools"] == [alone]
      end
    end

    test "gives a skill to an AI step and a coding agent's, a package's under its own heading",
         ctx do
      [%{slug: slug} | _more] = MishkaAutomation.Skills.plugins()

      for person <- ctx.people do
        workflow = workflow!(ctx)
        view = person |> shelf(workflow, :skills) |> choose("Write")
        assert text(view, "[data-testid=ai-library-group] h3") == "From packages"

        press(view, slug)
        assert %{"skills" => [^slug], "prompt" => "Write about it"} = settings(workflow, "Write")

        choose(view, "Hand")
        press(view, slug)
        assert %{"skills" => [^slug], "task" => "Name a city"} = settings(workflow, "Hand")
      end
    end

    test "searches and turns its pages, ten at a time, and reads nothing for it", ctx do
      view = ctx.people |> List.last() |> shelf(workflow!(ctx), :tools) |> choose("Desk")
      first = names(view)
      assert length(first) == 10

      {_done, asked} =
        MishkaAutomation.Test.Case.queries(fn ->
          view |> element("[data-testid=ai-library-next]") |> render_click()
          second = names(view)
          assert length(second) == 10 and first -- second == first
          assert text(view, "[data-testid=ai-library-page]") =~ "Page 2 of"

          search(view, "nothing is named so")
          assert text(view, "[data-testid=ai-library-empty]") =~ "Nothing in the library matches."
          view |> element("[data-testid=ai-library-clear]") |> render_click()
          assert names(view) == first
        end)

      assert asked == []
    end

    test "says why nothing can be given, and a press gives nothing", ctx do
      {_asks, alone} = two_tools(ctx)
      full = for n <- 1..40, do: "gone.tool_#{n}"
      workflow = workflow!(ctx, %{"tools" => full})
      view = ctx.people |> hd() |> shelf(workflow, :tools) |> search(alone)

      for {assigns, why} <- [
            {[selection: nil], "Select an AI step first, then give it tools or skills."},
            {[selection: {:node, "Wait"}], "Plain automation steps take no tools or skills."},
            {[selection: {:node, "Write"}], ~s("Write" asks a model once and calls no tools.)},
            {[selection: {:node, "Hand"}], ~s("Hand" works with its coding agent's own tools)},
            {[selection: {:node, "Desk"}], ~s("Desk" has 40, the most a step takes.)},
            {[editable?: false], "This page only shows the workflow now"}
          ] do
        change(view, assigns)
        assert text(view, "[data-testid=ai-library-hint][data-refused=true]") =~ why
        press(view, alone)
        assert text(view, "#said") =~ why
      end

      assert settings(workflow, "Desk")["tools"] == full
      refute settings(workflow, "Write")["tools"]
    end

    test "the skills name the Coding agent too, and one that is turned off gives nothing", ctx do
      text = "---\nname: house-style\ndescription: Any answer.\n---\nEnd with the line DONE."

      %{title: "House style", files: [%{path: "SKILL.md", text: text}]}
      |> MishkaAutomation.create_skill!(ctx.opts)
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, ctx.opts)
      |> MishkaAutomation.turn_skill_off!("Out of date", ctx.opts)

      for person <- ctx.people do
        workflow = workflow!(ctx)
        view = shelf(person, workflow, :skills)

        for selection <- [nil, {:node, "Wait"}] do
          change(view, selection: selection)

          assert text(view, "[data-testid=ai-library-hint][data-refused=true]") =~
                   "Select an AI step or a Coding agent first"
        end

        for step <- ~w(Write Hand) do
          view |> choose(step) |> press("house-style")
          assert text(view, "#said") =~ "no run gets its rules"
          refute settings(workflow, step)["skills"]
        end
      end
    end

    test "a name the site does not offer gives nothing", ctx do
      workflow = workflow!(ctx)
      view = ctx.people |> hd() |> shelf(workflow, :tools) |> choose("Desk")

      view
      |> element("[data-testid=ai-library-entry]:first-of-type", hd(names(view)))
      |> render_click(%{"name" => "made.up"})

      assert text(view, "#said") == ""
      refute settings(workflow, "Desk")["tools"]
    end
  end

  describe "the editor's Library" do
    test "has Steps, Tools and Skills, and gives to the step chosen on the canvas, for both",
         ctx do
      {_asks, alone} = two_tools(ctx)

      for person <- ctx.people do
        workflow = workflow!(ctx)
        view = editor(person, workflow)
        view |> element("#pb-kind-library-tab-tools") |> render_click()
        render_async(view)
        assert text(view, "[data-testid=ai-library-hint]") =~ "Select an AI step first"

        render_hook(view, "select", %{"type" => "node", "id" => "Desk"})
        view |> element("#pb-lefttab-library") |> render_click()
        render_async(view)
        view |> search(alone) |> press(alone)

        assert settings(workflow, "Desk")["tools"] == [alone]
        assert has_element?(view, "[data-testid=ai-library-given]")
        assert render(view) |> unmarked() =~ "was given to"

        render_hook(view, "undo", %{})
        refute settings(workflow, "Desk")["tools"]
        refute has_element?(view, "[data-testid=ai-library-given]")

        view |> element("#pb-kind-library-tab-skills") |> render_click()
        render_async(view)
        assert has_element?(view, "[data-testid=ai-library-skills]")
      end
    end

    test "searches the three tabs by one text, which stays when the tab changes, for both",
         ctx do
      {_asks, alone} = two_tools(ctx)

      for person <- ctx.people do
        view = editor(person, workflow!(ctx))
        view |> element("#pb-kind-library-search") |> render_change(%{"search" => alone})
        refute has_element?(view, "[data-testid=kind-entry]")

        view |> element("#pb-kind-library-tab-tools") |> render_click()
        render_async(view)
        assert has_element?(view, "#ai-library-tools-search input[value='#{alone}']")
        assert has_element?(view, "[data-testid=ai-library-entry][data-name='#{alone}']")
        search(view, "nothing is named so")
        assert has_element?(view, "[data-testid=ai-library-empty]")

        view |> element("#pb-kind-library-tab-skills") |> render_click()
        render_async(view)

        assert has_element?(
                 view,
                 "#ai-library-skills-search input[value='nothing is named so']"
               )

        assert has_element?(view, "[data-testid=ai-library-empty]")
        view |> element("[data-testid=ai-library-clear]") |> render_click()

        view |> element("#pb-kind-library-tab-steps") |> render_click()
        assert has_element?(view, "[data-testid=kind-entry]")
        refute has_element?(view, "#pb-kind-library-search input[value='nothing is named so']")
      end
    end

    test "Coding agent stands on the AI shelf as any other step", ctx do
      view = ctx.people |> hd() |> editor(workflow!(ctx))
      assert has_element?(view, "[data-graph-entry='steps:agent.session']")
      refute has_element?(view, "[data-testid=kind-entry-badge]")
    end
  end
end
