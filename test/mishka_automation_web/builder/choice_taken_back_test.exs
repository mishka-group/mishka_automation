# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ChoiceTakenBackTest do
  @moduledoc """
  A choice taken back in the builder's Inspector: put on its empty answer, or cleared, the panel
  shows at once what holds then, without a reload, and once more after an Undo. Pressed as a person
  does, as a master and as a site admin, on each kind of form that keeps its place while it is typed
  in: an AI step's Setup, a Coding agent step's, a group's and a start's
  (`MishkaAutomationWeb.FormState`).
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  @group "form[id^='group-setup-main']"
  @step "form[id^='step-setup-ask']"
  @start "[data-testid=trigger-setup] form"

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("taken-back@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, people: [master, admin], project: project, opts: opts}
  end

  # Opens a workflow of its own for each person, on the part `at` names. `pressed` may take the person too.
  defp each_person(ctx, draft, at, pressed) do
    for person <- ctx.people do
      workflow = workflow!(ctx, draft)
      view = open(person, workflow, at)

      if is_function(pressed, 3),
        do: pressed.(view, workflow, person),
        else: pressed.(view, workflow)
    end
  end

  defp open(person, workflow, at) do
    {:ok, view, _html} =
      build_conn_for_host()
      |> log_in(person)
      |> live(Routes.builder_path(workflow.id, at))

    render_async(view)
    view
  end

  defp workflow!(ctx, draft) do
    base = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [step("ai.generate", %{"prompt" => "Greet Ana."})]
    }

    create_workflow!(%{project_id: ctx.project.id, draft: Map.merge(base, draft)}, ctx.opts)
  end

  defp step(type, settings),
    do: %{
      "id" => "ask",
      "group" => "main",
      "type" => type,
      "name" => "Ask",
      "settings" => settings
    }

  defp main(settings), do: [Map.merge(%{"key" => "main", "name" => "Main"}, settings)]

  defp pick(view, form, field, value) do
    view
    |> form(form, %{"form" => %{field => value}})
    |> render_change(%{"_target" => ["form", field]})
  end

  defp undo(view), do: render_hook(view, "shortcut", %{"key" => "undo"})

  defp clear(view, field),
    do:
      view
      |> element("[id^='search-select-'][id$='-#{field}'] [phx-click=relation_clear]")
      |> render_click()

  defp held(workflow, id), do: Graph.get(session(workflow).document, id).data
  defp settings(workflow), do: held(workflow, "ask")["settings"]

  defp said(view, selector), do: view |> element(selector) |> render() |> unmarked()

  defp picked?(view, form, field, value),
    do:
      has_element?(
        view,
        "#{form} select[name='form[#{field}]'] option[value='#{value}'][selected]"
      )

  # An empty choice is drawn as the picked one, or no other is.
  defp nothing_picked?(view, form, field) do
    has_element?(view, "#{form} select[name='form[#{field}]']") and
      not has_element?(
        view,
        "#{form} select[name='form[#{field}]'] option[selected]:not([value=''])"
      )
  end

  # Takes the choice back twice: right away, and after an Undo put it there again.
  defp twice(view, taken_back, chosen, back) do
    chosen.()
    taken_back.()
    back.()
    undo(view)
    chosen.()
    taken_back.()
    back.()
  end

  describe "an AI step" do
    test "is its group's again as soon as As its group is pressed", ctx do
      each_person(ctx, %{"groups" => main(%{"runs_on" => "server"})}, [step: "ask"], fn view,
                                                                                        workflow ->
        shown = &has_element?(view, "[data-testid=ai-work-#{&1}] input:checked")
        assert shown.("group")
        pick(view, @step, "work", "api")
        # Something else in between, so the way back is a step of its own in the History.
        pick(view, @step, "prompt", "Greet Bea.")

        twice(
          view,
          fn -> pick(view, @step, "work", "group") end,
          fn ->
            assert shown.("api")
            assert settings(workflow)["work"] == "api"
            refute has_element?(view, "[name='form[if_off]']")
          end,
          fn ->
            assert shown.("group")
            refute shown.("api")
            assert said(view, "[data-testid=ai-work-hint]") =~ "The server agent does this step"
            assert has_element?(view, "[name='form[if_off]']")
            refute Map.has_key?(settings(workflow), "work")
          end
        )

        # Another setting typed after it does not write the model down again.
        pick(view, @step, "prompt", "Greet Cleo.")
        refute Map.has_key?(settings(workflow), "work")
        assert shown.("group")
      end)
    end

    test "runs on any machine again as soon as its machine is cleared", ctx do
      desk = ready_machine!(ctx, name: "Desk")
      own = %{"prompt" => "Greet Ana.", "work" => "mine", "machine" => desk.id}

      each_person(ctx, %{"steps" => [step("ai.generate", own)]}, [step: "ask"], fn view,
                                                                                   workflow ->
        twice(
          view,
          fn -> clear(view, "machine") end,
          fn ->
            assert settings(workflow)["machine"] == desk.id
            refute has_element?(view, "[data-testid=ai-reach]")
          end,
          fn ->
            refute settings(workflow)["machine"]
            assert has_element?(view, "[data-testid=ai-reach]")
            assert has_element?(view, "#{@step} select[name='form[agent]']")
          end
        )
      end)
    end

    test "shows no effort as soon as it is put back on what its job says", ctx do
      held = %{"prompt" => "Greet Ana.", "effort" => "high"}

      each_person(ctx, %{"steps" => [step("ai.generate", held)]}, [step: "ask"], fn view,
                                                                                    workflow ->
        twice(
          view,
          fn -> pick(view, @step, "effort", "") end,
          fn ->
            assert settings(workflow)["effort"] == "high"
            assert picked?(view, @step, "effort", "high")
          end,
          fn ->
            refute settings(workflow)["effort"]
            assert nothing_picked?(view, @step, "effort")
          end
        )
      end)
    end
  end

  test "a step's own tries are the workflow's again as soon as they are emptied", ctx do
    guard = "form[id^='step-guard']"

    ask =
      "ai.generate"
      |> step(%{"prompt" => "Greet Ana."})
      |> Map.put("retry", %{"max_attempts" => 4})

    each_person(ctx, %{"steps" => [ask]}, [step: "ask", chip: "guard"], fn view, workflow ->
      tries = "#{guard} [name='form[attempts]']"

      twice(
        view,
        fn -> pick(view, guard, "attempts", "") end,
        fn ->
          assert held(workflow, "ask")["retry"]["max_attempts"] == 4
          assert has_element?(view, tries <> "[value='4']")
        end,
        fn ->
          refute held(workflow, "ask")["retry"]["max_attempts"]
          assert has_element?(view, tries)
          refute has_element?(view, tries <> "[value='4']")
        end
      )
    end)
  end

  test "a Coding agent step runs where its group says again as soon as its machine is cleared",
       ctx do
    desk = ready_machine!(ctx, name: "Desk")
    lab = ready_machine!(ctx, name: "Lab")

    draft = %{
      "groups" => main(%{"runs_on" => lab.id}),
      "steps" => [step("agent.session", %{"task" => "Fix it", "machine" => desk.id})]
    }

    each_person(ctx, draft, [step: "ask"], fn view, workflow ->
      by_group = "it runs on the one machine its group \"Main\" names"

      twice(
        view,
        fn -> clear(view, "machine") end,
        fn ->
          assert settings(workflow)["machine"] == desk.id
          refute view |> render() |> unescaped() =~ by_group
        end,
        fn ->
          refute settings(workflow)["machine"]
          assert view |> render() |> unescaped() =~ by_group
        end
      )
    end)
  end

  describe "a group" do
    test "asks a model again as soon as Runs on is put back, from the server agent or a machine",
         ctx do
      desk = ready_machine!(ctx, name: "Desk")
      picker = "[id^='search-select-group-setup-main'][id$='-machine']"

      for {runs_on, choice, words} <- [
            {"server", "server", "A coding agent on the server does each AI step"},
            {desk.id, "machine", "This machine does each AI step"}
          ] do
        each_person(ctx, %{"groups" => main(%{"runs_on" => runs_on})}, [group: "main"], fn view,
                                                                                           workflow ->
          twice(
            view,
            fn -> pick(view, @group, "runs_on", "") end,
            fn ->
              assert held(workflow, "main")["runs_on"] == runs_on
              assert picked?(view, @group, "runs_on", choice)
              assert unmarked(render(view)) =~ words
              assert has_element?(view, picker) == (choice == "machine")
            end,
            fn ->
              refute held(workflow, "main")["runs_on"]
              assert nothing_picked?(view, @group, "runs_on")
              refute unmarked(render(view)) =~ words
              assert unmarked(render(view)) =~ "The AI steps in here ask a model of the site"
              refute has_element?(view, picker)
            end
          )
        end)
      end
    end

    test "inside one on the server agent is put back on the server, and its step says so", ctx do
      groups =
        main(%{"runs_on" => "server"}) ++ [%{"key" => "in", "name" => "In", "parent" => "main"}]

      steps = [Map.put(step("ai.generate", %{"prompt" => "Greet Ana."}), "group", "in")]
      inner = "form[id^='group-setup-in']"

      each_person(ctx, %{"groups" => groups, "steps" => steps}, [group: "in"], fn view,
                                                                                  workflow,
                                                                                  person ->
        offered =
          &has_element?(view, "#{inner} select[name='form[runs_on]'] option[value='#{&1}']", &2)

        assert offered.("", "As the group")
        assert offered.("api", "The server")

        pick(view, inner, "runs_on", "api")
        assert held(workflow, "in")["runs_on"] == "api"
        assert unmarked(render(view)) =~ "The AI steps in here ask a model of the site"
        # Something else in between, so the way back is a step of its own in the History.
        pick(view, inner, "note", "Small steps")

        twice(
          view,
          fn -> pick(view, inner, "runs_on", "") end,
          fn -> assert picked?(view, inner, "runs_on", "api") end,
          fn ->
            assert nothing_picked?(view, inner, "runs_on")
            assert unmarked(render(view)) =~ "The steps in here run where the group"
          end
        )

        undo(view)
        # What the group says of its tries is not touched by the other fields of its form.
        refute held(workflow, "in")["rules"]["retry"]
        :ok = written!(workflow)
        view = open(person, workflow, step: "ask")
        assert has_element?(view, "[data-testid=ai-work-group] input:checked")
        assert said(view, "[data-testid=ai-work-hint]") =~ "A model of the site does this step"
        refute has_element?(view, "[name='form[if_off]']")
      end)
    end

    test "takes the workflow's Then and failure rule again as soon as they are put back", ctx do
      rules = %{"on_failure" => "continue", "retry" => %{"times" => 1, "then" => "carry_on"}}

      each_person(ctx, %{"groups" => main(%{"rules" => rules})}, [group: "main"], fn view,
                                                                                     workflow ->
        for {field, kept} <- [
              {"on_failure", & &1["on_failure"]},
              {"retry_then", &get_in(&1, ["retry", "then"])}
            ] do
          was = kept.(rules)

          twice(
            view,
            fn -> pick(view, @group, field, "") end,
            fn ->
              assert kept.(held(workflow, "main")["rules"]) == was
              assert picked?(view, @group, field, was)
            end,
            fn ->
              refute kept.(held(workflow, "main")["rules"] || %{})
              assert nothing_picked?(view, @group, field)
            end
          )
        end
      end)
    end
  end

  test "a start waits as long as the site says again as soon as its own wait is emptied", ctx do
    own = %{
      "event" => "cms_core:page:before_create",
      "timeout_ms" => 500,
      "fallback" => "refuse",
      "refusal" => "Ask again in a minute."
    }

    typed = fn view, field, value ->
      view
      |> form(@start, %{"form" => %{"settings" => %{field => value}}})
      |> render_change(%{"_target" => ["form", "settings", field]})
    end

    each_person(
      ctx,
      %{"triggers" => [%{"type" => "event", "settings" => own}]},
      [step: "trigger"],
      fn
        view, workflow ->
          start = fn -> held(workflow, "trigger")["trigger"]["settings"] end
          wait = "#{@start} [name='form[settings][timeout_ms]']"

          twice(
            view,
            fn -> typed.(view, "timeout_ms", "") end,
            fn ->
              assert start.()["timeout_ms"] == 500
              assert has_element?(view, wait <> "[value='500']")
            end,
            fn ->
              refute start.()["timeout_ms"]
              refute has_element?(view, wait <> "[value='500']")
            end
          )

          sentence = "#{@start} [name='form[settings][refusal]']"

          twice(
            view,
            fn -> typed.(view, "fallback", "pass") end,
            fn -> assert has_element?(view, sentence) end,
            fn -> refute has_element?(view, sentence) end
          )
      end
    )
  end

  defp unescaped(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked()
end
