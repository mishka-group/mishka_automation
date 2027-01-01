# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepAITest do
  @moduledoc """
  An AI step in the builder's Step tab (#266), against a stand-in provider, for the five types and as
  a master and a site admin:

    * its chips Prompt, Tools, Skills and Checks stand before Guard, Logs and Sandbox, and the Prompt
      draws only what its type holds;
    * what is typed is saved setting by setting, so the prompt never puts the tools or the skills
      back, and a chip opened again opens on what is saved;
    * the pickers of tools, skills and models search, page and refuse what the site does not offer;
    * a judge that would grade its own work is said as a candidate is picked;
    * the workflow built this way builds and runs in the sandbox.
  """
  # The stand-in's provider kind is a plugin and serve_localhost!/1 marks the CMS for the node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaAutomation.Test.Engine
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.Builder.Shelf
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Repo
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.Definition
  alias MishkaAutomationWeb.AI.StepInspector
  alias MishkaAutomationWeb.Builder.{Document, Live, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsBuilderWeb.Live.KindAudit
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  @settings %{
    "ai.generate" => %{"prompt" => "Write about it"},
    "ai.extract" => %{
      "prompt" => "Read it",
      "fields" => [%{"name" => "total", "kind" => "number", "needed" => true, "help" => ""}]
    },
    "ai.classify" => %{
      "prompt" => "Sort it",
      "labels" => [
        %{"key" => "refund", "means" => "Money back"},
        %{"key" => "question", "means" => "Something else"}
      ]
    },
    "ai.compare" => %{
      "prompt" => "A title",
      "candidates" => [%{"job" => "writing"}, %{"job" => "hardest"}]
    },
    "ai.agent" => %{"prompt" => "Tidy the drafts"}
  }

  setup :serve_localhost!

  setup %{site: site} = ctx do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    master = create_admin("step-ai-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    stand_in = AI.stand_in!()

    %{models: models} =
      AI.provider!(stand_in,
        actor: admin,
        tenant: site.id,
        models: ctx[:models] || ["stand-in-small", "stand-in-large"]
      )

    project = create_project!(%{name: "Desk"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      admin: admin,
      conns: %{
        master: log_in(build_conn_for_host(), master),
        admin: log_in(build_conn_for_host(), admin)
      },
      project: project,
      models: models,
      stand_in: stand_in,
      opts: opts
    }
  end

  defp workflow!(ctx, type, settings \\ nil) do
    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => type,
          "name" => "Ask",
          "settings" => settings || @settings[type]
        }
      ]
    }

    create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
  end

  defp open(conn, workflow) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "ask"))
    render_async(view)
    view
  end

  # The page takes the change, saves it in a task, and saves again what came meanwhile.
  defp settings(view, workflow) do
    settled(view)

    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    saved.draft["steps"] |> Enum.find(&(&1["id"] == "ask")) |> Map.fetch!("settings")
  end

  defp group(view, workflow) do
    _settings = settings(view, workflow)

    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    hd(saved.draft["groups"])
  end

  # What the Audit says stops a publish of the saved draft.
  defp wrong(ctx, workflow), do: found(ctx, workflow, :error)

  # What the Audit lists of the saved draft at a level, its plugins' findings too.
  defp found(ctx, workflow, level) do
    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    {:ok, graph} = saved.draft |> Document.to_graph() |> Graph.builder()

    dumped = Graph.dump(graph)
    asked = %{id: workflow.id, actor: ctx.admin, site_id: ctx.site.id}

    WorkflowKind
    |> KindAudit.findings(Document.problems(dumped, asked), dumped, asked)
    |> Enum.filter(&(&1.level == level))
  end

  defp chip(view, key) do
    view |> element("#step-chip-#{key}") |> render_click()
    render_async(view)
    view
  end

  defp chips(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[id^=step-chip-]")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "step-chip-", ""))
  end

  defp type(view, values, prefix \\ "step-setup") do
    view |> form("#" <> form_id(view, prefix), %{"form" => values}) |> render_change()
    view
  end

  defp form_id(view, prefix) do
    [id | _more] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("form[id^='#{prefix}-ask']")
      |> LazyHTML.attribute("id")

    id
  end

  defp names(view, selector) do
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

  defp for_each_person(ctx, fun), do: Enum.each([:master, :admin], &fun.(ctx.conns[&1]))

  @lessons "The approved lessons in its reach"

  describe "Answer from notes" do
    @find %{
      "id" => "find",
      "group" => "main",
      "type" => "knowledge.search",
      "name" => "Find the notes",
      "settings" => %{"query" => "{{input.question}}"}
    }

    defp answers!(ctx, before) do
      ask = %{
        "id" => "ask",
        "group" => "main",
        "type" => "ai.answer",
        "name" => "Ask",
        "settings" => %{"job" => "default", "max_tokens" => 600}
      }

      draft = %{
        "meta" => %{"name" => "Desk"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => before ++ [ask]
      }

      create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    end

    test "asks a question of the search picked from a list, with no prompt, for both", ctx do
      for_each_person(ctx, fn conn ->
        workflow = answers!(ctx, [@find])
        view = open(conn, workflow)

        for field <- ~w(question sources instructions max_tokens model),
            do: assert(has_element?(view, "[name^='form[#{field}]']"), field)

        for field <- ~w(prompt rounds rubric unsure),
            do: refute(has_element?(view, "[name^='form[#{field}]']"), field)

        assert render(view) =~ "The question"
        assert render(view) =~ "What a Search Knowledge step before it found."
        refute has_element?(view, "#step-ask-assistant")

        hits = "{{steps.find.output.hits}}"
        type(view, %{"question" => "{{input.question}}", "sources" => hits})

        assert %{"question" => "{{input.question}}", "sources" => ^hits} =
                 settings(view, workflow)

        assert render(view) =~ "Find the notes"
        assert wrong(ctx, workflow) == []
      end)
    end

    test "with no search before it, says which step is missing, and does not publish", ctx do
      workflow = answers!(ctx, [])
      view = open(ctx.conns.admin, workflow)

      assert render(view) =~ "Add a Search Knowledge step first."
      assert wrong(ctx, workflow) != []
    end
  end

  describe "the Prompt" do
    @shown %{
      "ai.generate" => {~w(model), ~w(rounds max_cost rubric)},
      "ai.extract" => {~w(model), ~w(rounds unsure rubric)},
      "ai.classify" => {~w(model unsure), ~w(rounds rubric)},
      "ai.compare" => {~w(rubric judge_max_tokens), ~w(rounds unsure)},
      "ai.agent" =>
        {~w(model rounds max_tool_calls max_minutes max_cost timeout_hours), ~w(rubric unsure)}
    }

    for type <- ~w(ai.generate ai.extract ai.classify ai.compare ai.agent) do
      test "of #{type} draws what the type holds and saves what is typed, for both", ctx do
        {shown, hidden} = @shown[unquote(type)]

        for_each_person(ctx, fn conn ->
          workflow = workflow!(ctx, unquote(type))
          view = open(conn, workflow)

          assert chips(view) == ~w(setup tools skills checks guard logs sandbox)

          for field <- ["prompt", "instructions", "max_tokens" | shown],
              do: assert(has_element?(view, "[name^='form[#{field}]']"), field)

          for field <- hidden, do: refute(has_element?(view, "[name^='form[#{field}]']"), field)

          type(view, %{"prompt" => "Say {{input.what}}", "max_tokens" => "300"})

          assert %{"prompt" => "Say {{input.what}}", "max_tokens" => 300} =
                   settings(view, workflow)

          assert {:ok, _built} = settings_module(unquote(type)).builder(settings(view, workflow))

          for {key, value} <- Map.delete(@settings[unquote(type)], "prompt"),
              do: assert(settings(view, workflow)[key] == value, key)
        end)
      end
    end

    test "a classify step says how its labels lead on, in the last place of its group and not",
         ctx do
      workflow = workflow!(ctx, "ai.classify")
      view = open(ctx.conns.admin, workflow)
      assert has_element?(view, "[data-testid=ai-step-leads]", "Each label can lead to its own")

      {:ok, _session} =
        DocumentSession.apply_op(session(workflow).token, %{
          "kind" => "add_node",
          "container" => "main",
          "item" => %{"id" => "after", "type" => "delay", "label" => "Wait"}
        })

      render(view)
      assert has_element?(view, "[data-testid=ai-step-leads]", "Whichever label it picks")

      plain = open(ctx.conns.admin, workflow!(ctx, "ai.generate"))
      refute has_element?(plain, "[data-testid=ai-step-leads]")
    end

    test "Versions and tests leads to this prompt, for who may open that page", ctx do
      workflow = workflow!(ctx, "ai.generate")
      path = Routes.prompt_versions_path(workflow.id, "ask")

      for_each_person(ctx, fn conn ->
        assert conn
               |> open(workflow)
               |> has_element?(
                 "[data-testid=ai-prompt-versions][href='#{path}']:not([data-phx-link])"
               )
      end)

      {:ok, page, _html} = live(ctx.conns.admin, path)
      settled(page)
      assert has_element?(page, "[data-testid=checks-versions-none]", "no version yet")
    end

    test "typing in the prompt is one field's edit, named in the History", ctx do
      workflow = workflow!(ctx, "ai.generate")
      view = open(ctx.conns.admin, workflow)

      entries =
        for prompt <- ["Write a", "Write a line"] do
          view
          |> form("#" <> form_id(view, "step-setup"), %{"form" => %{"prompt" => prompt}})
          |> render_change(%{"_target" => ["form", "prompt"]})

          session(workflow).last_entry
        end

      assert [%{label: "Prompt of Ask"}] = Enum.uniq_by(entries, & &1.label)

      assert [{"ask", "typed:prompt"}] =
               entries |> Enum.map(&{&1.node_id, &1.field}) |> Enum.uniq()

      type(view, %{"max_tokens" => "300"})
      assert %{node_id: "ask", field: "typed:max_tokens"} = session(workflow).last_entry
    end

    test "the rows of an answer and the classes are added, filled in and taken away in the form",
         ctx do
      for {type, list, name, more} <- [
            {"ai.extract", "fields", "name", %{"help" => "Its title."}},
            {"ai.classify", "labels", "key", %{"means" => "Money back"}}
          ] do
        for_each_person(ctx, fn conn ->
          workflow = workflow!(ctx, type, %{"prompt" => "Read", list => []})
          view = open(conn, workflow)
          add = "[phx-click=add_nested][phx-value-field=#{list}]"
          for _ <- 1..2, do: view |> element(add) |> render_click()

          for {at, said} <- [{"0", "one"}, {"1", "two"}],
              do: type(view, %{list => %{at => Map.put(more, name, said)}})

          assert ["one", "two"] = Enum.map(settings(view, workflow)[list], & &1[name])

          for left <- [["two"], []] do
            view
            |> element("[phx-click=remove_nested][phx-value-field=#{list}][phx-value-index='0']")
            |> render_click()

            assert Enum.map(settings(view, workflow)[list] || [], & &1[name]) == left
          end
        end)
      end
    end

    defp settings_module(type) do
      {:ok, module} = MishkaAutomation.Plugins.fetch(:step_types, type)
      MishkaAutomation.Plugins.values(module).settings
    end

    test "a saved field of an extract shows its kind, one with none the kind it stands for",
         ctx do
      field = &Map.merge(%{"name" => &1, "needed" => true, "help" => ""}, &2)

      fields = [
        field.("title", %{"kind" => "text"}),
        field.("total", %{"kind" => "number"}),
        field.("note", %{})
      ]

      for_each_person(ctx, fn conn ->
        view = open(conn, workflow!(ctx, "ai.extract", %{"prompt" => "Read", "fields" => fields}))

        for {kind, at} <- Enum.with_index(["text", "number", "text"]) do
          select = "select[name='form[fields][#{at}][kind]']"
          assert has_element?(view, select <> " option[value=#{kind}][selected]"), "field #{at}"
        end

        view |> element("[phx-click=add_nested][phx-value-field=fields]") |> render_click()
        added = "[name='form[fields][3][kind]'] option[value=text][selected]"
        assert has_element?(view, added)
        assert has_element?(view, "input[type=checkbox][name='form[fields][3][needed]'][checked]")
      end)
    end

    test "Most rounds says the site's own limit where it is lower than what a step may ask",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      workflow = workflow!(ctx, "ai.agent")

      for {limit, lower?} <- [{4, true}, {20, false}] do
        {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"agent_rounds" => limit})

        for_each_person(ctx, fn conn ->
          told = conn |> open(workflow) |> render() |> unmarked()
          assert told =~ "Model calls, 1 to 20."
          assert told =~ "This site stops every agent step after 4" == lower?
        end)
      end

      assert {:error, %{"agent_rounds" => _refused}} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"agent_rounds" => 21})
    end

    test "a model with no known price says what cannot count it and what still stops it", ctx do
      for_each_person(ctx, fn conn ->
        view = open(conn, workflow!(ctx, "ai.agent"))
        told = text(view, "[data-testid=ai-job-no-price]")
        assert told =~ "Most cost and the budgets cannot count it"
        assert told =~ "Most rounds and Most tool calls still stop the step"
      end)

      view = open(ctx.conns.admin, workflow!(ctx, "ai.generate"))
      assert text(view, "[data-testid=ai-job-no-price]") =~ "the budgets cannot count it"
      refute text(view, "[data-testid=ai-job-no-price]") =~ "Most cost"

      for {_id, model} <- ctx.models,
          do:
            model
            |> Ash.Changeset.for_update(:update, %{price_in: 1, price_out: 5}, ctx.opts)
            |> Ash.update!()

      view = open(ctx.conns.admin, workflow!(ctx, "ai.agent"))
      refute has_element?(view, "[data-testid=ai-job-no-price]")
    end

    test "Publish lists every warning the Audit lists, a model with no known price too", ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.agent")
        view = open(conn, workflow)
        render_hook(view, "stage_publish", %{})

        window =
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-testid=publish-warning], [data-testid=publish-wait]")

        assert window |> LazyHTML.text() |> unmarked() =~ "No price is known for"
        assert Enum.count(window) == length(found(ctx, workflow, :warning))

        for %{suggestion: "" <> what_to_do} = found <- found(ctx, workflow, :warning),
            not MishkaAutomation.Builder.Publishing.holds?(found) do
          assert window |> LazyHTML.text() |> unmarked() =~ unmarked(what_to_do)
        end
      end)
    end

    test "an agent is picked once a machine for it is ready, and with what happens when it is off",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      view = open(ctx.conns.admin, workflow)

      assert has_element?(view, "[data-testid=ai-work-api] input:checked:not([disabled])")
      assert has_element?(view, "[data-testid=ai-work-server] input[disabled]")
      assert text(view, "[data-testid=ai-work-later]") =~ "No server runner is paired"
      refute has_element?(view, "[data-testid=ai-reach]")

      type(view, %{"work" => "mine"})
      assert has_element?(view, "[data-testid=ai-work-mine] input:checked")
      assert text(view, "[data-testid=ai-work-hint]") =~ "Your own agent on your own machine"
      assert has_element?(view, "[data-testid=ai-reach-push] input[disabled]")
      assert text(view, "[data-testid=ai-reach-later]") =~ "No machine with a runner is paired"
      assert has_element?(view, "[data-testid=ai-job-facts]")

      type(view, %{"work" => "mine", "if_off" => "stop", "hours" => "3"})
      refute has_element?(view, "[data-testid=ai-job-facts]")

      assert %{"work" => "mine", "if_off" => "stop", "hours" => 3} =
               settings(view, workflow)
    end

    test "Server agent and Send it to my machine are saved, and name a machine that is not ready",
         ctx do
      server = ready_machine!(ctx, kind: :server, name: "Rack")
      ready_machine!(ctx, name: "Desk")

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = open(conn, workflow)
        refute has_element?(view, "[data-testid=ai-work-later]")

        type(view, %{"work" => "server"})
        assert has_element?(view, "[data-testid=ai-work-server] input:checked")
        assert text(view, "[data-testid=ai-work-hint]") =~ "The key on that machine pays"
        refute has_element?(view, "[data-testid=ai-reach]")

        type(view, %{"work" => "mine"})
        type(view, %{"reach" => "push"})
        assert text(view, "[data-testid=ai-reach-hint]") =~ "with nobody there"
        assert %{"work" => "mine", "reach" => "push"} = settings(view, workflow)
      end)

      Ash.Seed.update!(server, %{programs: [%{hd(server.programs) | "key" => false}]})
      view = open(ctx.conns.admin, workflow!(ctx, "ai.generate"))
      assert has_element?(view, "[data-testid=ai-work-server] input[disabled]")

      assert text(view, "[data-testid=ai-work-later]") =~
               "Rack is not ready. It has no key for claude-haiku-5-5."
    end

    test "one machine is picked by name, of those its project may send work to, for both", ctx do
      desk = ready_machine!(ctx, name: "Desk")
      elsewhere = create_project!(%{name: "Elsewhere"}, ctx.opts)
      ready_machine!(ctx, name: "Theirs", project_ids: [elsewhere.id])

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = open(conn, workflow)
        type(view, %{"work" => "mine"})
        picker = "[id^='search-select-step-setup-ask'][id$='-machine']"

        view |> element(picker) |> render_hook("relation_focus", %{"filter" => "machine"})
        render_async(view)
        list = view |> element("#{picker} [data-role=gervaz-relation-list]") |> render()
        assert unmarked(list) =~ "Desk · Claude Code"
        refute list =~ "Theirs"

        view
        |> element(picker)
        |> render_hook("relation_select", %{
          "field" => "machine",
          "id" => desk.id,
          "label" => "Desk"
        })

        assert %{"work" => "mine", "machine" => id} = settings(view, workflow)
        assert id == desk.id
        # The named machine is the choice of the agent and of the way there too.
        refute has_element?(view, "[data-testid=ai-reach]")

        # Another change leaves it, also where the form opens again.
        type(view, %{"hours" => "3"})
        assert %{"machine" => ^id, "hours" => 3} = settings(view, workflow)
        type(open(conn, workflow), %{"hours" => "4"})
        assert %{"machine" => ^id} = settings(view, workflow)
      end)
    end

    test "a group says who does its steps, and a step of it may choose for itself, for both",
         ctx do
      desk = ready_machine!(ctx, name: "Desk")

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = open(conn, workflow)
        refute has_element?(view, "[data-testid=ai-work-group]")
        # What nobody chose is not written down, so a group may still say it.
        type(view, %{"prompt" => "Greet Ana."})
        refute Map.has_key?(settings(view, workflow), "work")

        {:ok, tab, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))

        runs_on =
          &(tab
            |> form("#group-setup-main-form", %{"form" => %{"runs_on" => &1}})
            |> render_change())

        runs_on.("server")
        assert group(tab, workflow)["runs_on"] == "server"
        assert unmarked(render(tab)) =~ "A coding agent on the server does each AI step in here"

        runs_on.("machine")
        # Nothing is named until one is picked.
        refute Map.has_key?(group(tab, workflow), "runs_on")
        picker = "[id^='search-select-group-setup-main'][id$='-machine']"

        tab
        |> element(picker)
        |> render_hook("relation_select", %{
          "field" => "machine",
          "id" => desk.id,
          "label" => "Desk"
        })

        assert group(tab, workflow)["runs_on"] == desk.id

        tab
        |> form("#group-setup-main-form", %{"form" => %{"note" => "Greets"}})
        |> render_change()

        assert %{"runs_on" => id, "note" => "Greets"} = group(tab, workflow)
        assert id == desk.id

        view = open(conn, workflow)
        assert has_element?(view, "[data-testid=ai-work-group] input:checked")

        assert text(view, "[data-testid=ai-work-hint]") =~
                 ~s(One machine does this step, as its group "Main" says)

        refute has_element?(view, "[data-testid=ai-reach]")

        type(view, %{"hours" => "3"})
        assert %{"hours" => 3} = kept = settings(view, workflow)
        refute Map.has_key?(kept, "work")

        type(view, %{"work" => "api"})
        assert %{"work" => "api"} = settings(view, workflow)
        type(view, %{"work" => "group"})
        refute Map.has_key?(settings(view, workflow), "work")
      end)
    end

    test "a step that is asked turn by turn says which step an own agent has", ctx do
      view = open(ctx.conns.admin, workflow!(ctx, "ai.agent"))
      assert has_element?(view, "[data-testid=ai-work-mine] input[disabled]")
      assert text(view, "[data-testid=ai-work-later]") =~ "add the step Coding agent"
    end

    test "the job says its model, effort and fallback, and whether the cheaper model may answer",
         ctx do
      view = open(ctx.conns.admin, workflow!(ctx, "ai.generate"))

      assert text(view, "[data-testid=ai-job-model]") == "stand-in-small"
      assert text(view, "[data-testid=ai-job-effort]") == "medium"
      assert text(view, "[data-testid=ai-job-facts]") =~ "If it fails stand-in-large fallback"
      assert text(view, "[data-testid=ai-job-fallback]") == "stand-in-large"
      assert text(view, "[data-testid=ai-job-cheaper]") =~ "may use the cheaper model"
    end

    test "a second model that did not pass Safety is no fallback: the step stops, with why and the way to Safety",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      large = ctx.models["stand-in-large"]

      :ok =
        MishkaAutomation.Evals.Safety.keep([large.id], ctx.site.id, {:failed, "A tool is held"})

      for conn <- [ctx.conns.admin, ctx.conns.master] do
        view = open(conn, workflow)
        assert text(view, "[data-testid=ai-job-fallback]") == "the step stops"
        refute text(view, "[data-testid=ai-job-facts]") =~ "fallback"
        assert text(view, "[data-testid=ai-job-cheaper]") == "the same model answers"

        assert text(view, "[data-testid=ai-job-left-out]") =~
                 ~s(Its second model is left out. stand-in-large did not pass Safety: the example "A tool is held" failed.)

        assert has_element?(view, "[data-testid=ai-job-safety][href*=safety]")
      end
    end

    test "a model of its own has the fallback picked under it, and a job has its own", ctx do
      %{"stand-in-large" => large, "stand-in-small" => small} = ctx.models
      workflow = workflow!(ctx, "ai.generate", %{"prompt" => "x", "model_id" => large.id})
      view = open(ctx.conns.admin, workflow)
      assert text(view, "[data-testid=ai-job-fallback]") == "the step stops"

      pick(view, %{fallback_id: small.id})
      assert %{"fallback_id" => id, "model_id" => own} = settings(view, workflow)
      assert {id, own} == {small.id, large.id}
      assert text(view, "[data-testid=ai-job-fallback]") == "stand-in-small"

      pick(view, %{model: "job:default"})
      assert %{"job" => "default"} = kept = settings(view, workflow)
      refute kept["fallback_id"]
    end

    test "a model the step names itself says that it did not pass Safety", ctx do
      large = ctx.models["stand-in-large"]
      workflow = workflow!(ctx, "ai.generate", %{"prompt" => "x", "model_id" => large.id})
      model = &text(open(&1, workflow), "[data-testid=ai-job-model]")

      assert model.(ctx.conns.admin) == "stand-in-large"

      :ok =
        MishkaAutomation.Evals.Safety.keep([large.id], ctx.site.id, {:failed, "A tool is held"})

      for conn <- [ctx.conns.admin, ctx.conns.master],
          do: assert(model.(conn) == "stand-in-large (did not pass Safety)")
    end

    test "a job with no model on the site says the step fails", ctx do
      view =
        open(
          ctx.conns.admin,
          workflow!(ctx, "ai.generate", %{"prompt" => "x", "job" => "writing"})
        )

      assert text(view, "[data-testid=ai-job-no-model]") =~ "has no model on this site"
    end

    test "a model picked takes the place of the job, and the job of the model", ctx do
      workflow = workflow!(ctx, "ai.generate", %{"prompt" => "x", "job" => "writing"})
      view = open(ctx.conns.admin, workflow)
      model = ctx.models["stand-in-large"].id

      pick(view, %{model: "model:" <> model})
      assert %{"model_id" => ^model} = kept = settings(view, workflow)
      refute Map.has_key?(kept, "job")

      pick(view, %{model: "job:default"})
      assert %{"job" => "default"} = kept = settings(view, workflow)
      refute Map.has_key?(kept, "model_id")
    end

    test "an emptied box takes the setting out, and a word in a number is left as it was", ctx do
      workflow =
        workflow!(ctx, "ai.agent", %{
          "prompt" => "x",
          "instructions" => "Be kind",
          "rounds" => 5,
          "max_cost" => 0.5
        })

      view = open(ctx.conns.admin, workflow)
      type(view, %{"instructions" => "   ", "rounds" => "many", "max_cost" => ""})

      kept = settings(view, workflow)
      refute Map.has_key?(kept, "instructions")
      refute Map.has_key?(kept, "max_cost")
      assert kept["rounds"] == 5

      type(view, %{"rounds" => "50"})
      assert has_element?(view, "[data-testid=ai-step-inspector]", "20")
    end

    test "an address typed as the picture is refused under its field and stops a publish", ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = open(conn, workflow)
        type(view, %{"picture" => "https://pictures.example/cat.png"})

        said = "It takes the id of a file of the media library, never an address."
        assert text(view, "#" <> form_id(view, "step-setup")) =~ said
        assert Enum.any?(wrong(ctx, workflow), &(&1.level == :error and &1.message =~ said))
        assert Live.stage_state(%{id: workflow.id, actor: ctx.admin}) == :blocked

        # A value of the run is judged as it runs.
        type(view, %{"picture" => "{{input.id}}"})
        refute text(view, "#" <> form_id(view, "step-setup")) =~ said
        refute Enum.any?(wrong(ctx, workflow), &(&1.message =~ said))
      end)
    end

    test "a cap that caps nothing is kept as typed, said by the Audit, and stops a publish",
         ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.agent")
        view = open(conn, workflow)
        type(view, %{"max_cost" => "-5"})
        assert settings(view, workflow)["max_cost"] == -5

        assert [%{level: :error, field: "max_cost", node: "ask", message: said}] =
                 wrong(ctx, workflow)

        assert unmarked(said) == "Most cost must be 0.01 or more. Leave it empty for no cap."
        assert Live.stage_state(%{id: workflow.id, actor: ctx.admin}) == :blocked

        said = "must be 0.01 or more"
        assert text(view, "#" <> form_id(view, "step-setup")) =~ said

        # Opened again, it says so with nothing typed, and the draft is as it was.
        kept = settings(view, workflow)
        view = open(conn, workflow)
        assert text(view, "#" <> form_id(view, "step-setup")) =~ said
        assert text(view, "#" <> form_id(view, "step-setup")) =~ @settings["ai.agent"]["prompt"]
        assert settings(view, workflow) == kept

        type(view, %{"max_cost" => "0.5"})
        assert settings(view, workflow)["max_cost"] == 0.5
        refute text(view, "#" <> form_id(view, "step-setup")) =~ said
        assert wrong(ctx, workflow) == []
      end)
    end

    test "the rows of a read step are added and named, a half typed one kept out of the rest",
         ctx do
      workflow = workflow!(ctx, "ai.extract")
      view = open(ctx.conns.admin, workflow)

      type(view, %{
        "fields" => %{"0" => %{"name" => "total", "kind" => "whole_number", "help" => "In cents"}}
      })

      assert [%{"name" => "total", "kind" => "whole_number", "help" => "In cents"}] =
               settings(view, workflow)["fields"]
    end

    test "the labels and the fields go up and down a place and are saved so, for both", ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.classify")
        view = open(conn, workflow)
        view |> element("[data-role=gervaz-move-down]:not([disabled])") |> render_click()

        assert [%{"key" => "question"}, %{"key" => "refund", "means" => "Money back"}] =
                 settings(view, workflow)["labels"]

        type(view, %{"labels" => %{"0" => %{"key" => "other", "means" => "Something else"}}})
        view |> element("[data-role=gervaz-move-up]:not([disabled])") |> render_click()

        assert ["refund", "other"] =
                 Enum.map(settings(view, workflow)["labels"], & &1["key"])

        fields = for name <- ~w(total date), do: %{"name" => name, "kind" => "text"}
        workflow = workflow!(ctx, "ai.extract", %{"prompt" => "Read it", "fields" => fields})
        view = open(conn, workflow)
        view |> element("[data-role=gervaz-move-up]:not([disabled])") |> render_click()
        assert ["date", "total"] = Enum.map(settings(view, workflow)["fields"], & &1["name"])
      end)
    end

    test "the most letters of a text field are typed, kept as another is, and refused past 20,000",
         ctx do
      for_each_person(ctx, fn conn ->
        for type <- ~w(ai.extract ai.agent) do
          fields = [%{"name" => "title", "kind" => "text", "needed" => true, "help" => ""}]
          workflow = workflow!(ctx, type, %{"prompt" => "x", "fields" => fields})
          view = open(conn, workflow)

          type(view, %{"fields" => %{"0" => %{"most" => "500"}}})
          assert [%{"name" => "title", "most" => 500}] = settings(view, workflow)["fields"]

          type(view, %{"fields" => %{"0" => %{"help" => "One line"}}})
          assert [%{"help" => "One line", "most" => 500}] = settings(view, workflow)["fields"]
          assert wrong(ctx, workflow) == []

          type(view, %{"fields" => %{"0" => %{"most" => "20001"}}})
          assert unmarked(render(view)) =~ "Its most letters are a whole number from 1 to 20,000."

          type(view, %{"fields" => %{"0" => %{"most" => ""}}})
          assert [field] = settings(view, workflow)["fields"]
          refute Map.has_key?(field, "most")
        end
      end)
    end

    test "+ Skill opens the Skills with their list, and back the prompt is what was typed", ctx do
      workflow = workflow!(ctx, "ai.generate")
      view = open(ctx.conns.admin, workflow)
      type(view, %{"prompt" => "Typed and kept"})

      view |> element("#step-add-skill") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=ai-picks-skills] [data-testid=ai-pick-panel]")

      chip(view, "setup")
      assert text(view, "[data-testid=ai-prompt]") == "Typed and kept"
      type(view, %{"max_tokens" => "200"})
      assert %{"prompt" => "Typed and kept", "max_tokens" => 200} = settings(view, workflow)
    end

    test "+ Skill opens the list though a save ends before the Skills are shown", ctx do
      view = open(ctx.conns.admin, workflow!(ctx, "ai.generate"))

      [id] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=ai-step-inspector]")
        |> LazyHTML.attribute("id")

      # The press, then the update of the Prompt a save sends, then the chip the press turned to.
      for assigns <- [[adding?: true], [chip: "setup"]],
          do: Phoenix.LiveView.send_update(view.pid, StepInspector, [id: id] ++ assigns)

      chip(view, "skills")
      assert has_element?(view, "[data-testid=ai-picks-skills] [data-testid=ai-pick-panel]")

      chip(view, "setup")
      chip(view, "skills")
      refute has_element?(view, "[data-testid=ai-picks-skills] [data-testid=ai-pick-panel]")
    end
  end

  # What a picker of the form does: `MishkaGervaz.Form.Web.Live.put_values/2` from the page.
  defp pick(view, values) do
    Phoenix.LiveView.send_update(view.pid, MishkaGervaz.Form.Web.Live,
      id: component(view),
      put_values: values
    )

    render(view)
  end

  defp component(view), do: view |> form_id("step-setup") |> String.replace_suffix("-form", "")

  describe "the Tools" do
    test "a step that asks once calls none, and says so", ctx do
      view = ctx.conns.admin |> open(workflow!(ctx, "ai.generate")) |> chip("tools")
      assert has_element?(view, "[data-testid=ai-step-no-tools]")
      refute has_element?(view, "[data-testid=ai-pick-add]")
    end

    test "an agent's are searched, paged, picked, asked first and taken off, for both", ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.agent")
        view = conn |> open(workflow) |> chip("tools")
        assert has_element?(view, "[data-testid=ai-pick-none]")

        view |> element("[data-testid=ai-pick-add]") |> render_click()
        first = names(view, "[data-testid=ai-pick-row]")
        assert length(first) == 10

        view |> element("[data-testid=ai-pick-next]") |> render_click()
        second = names(view, "[data-testid=ai-pick-row]")
        assert second != [] and first -- second == first
        assert text(view, "[data-testid=ai-pick-page]") =~ "Page 2 of"

        search(view, "nothing is named so")
        assert text(view, "[data-testid=ai-pick-empty]") =~ "Nothing matches"

        search(view, "automation runs")
        [tool | _more] = names(view, "[data-testid=ai-pick-row]:not([disabled])")
        view |> element("[data-testid=ai-pick-row][data-name='#{tool}']") |> render_click()
        assert %{"tools" => [^tool]} = settings(view, workflow)

        view
        |> element("[data-testid=ai-pick-card][data-name='#{tool}'] [data-way=ask]")
        |> render_click()

        assert %{"tools" => [^tool], "ask_before" => [^tool], "prompt" => "Tidy the drafts"} =
                 settings(view, workflow)

        assert text(view, "#step-chip-tools") == "Tools 1"

        view
        |> element("[data-testid=ai-pick-card][data-name='#{tool}'] [data-way=never]")
        |> render_click()

        assert %{"tools" => [], "ask_before" => []} = settings(view, workflow)
      end)
    end

    test "a name the site does not offer is never added, and one that is gone says so", ctx do
      workflow = workflow!(ctx, "ai.agent", %{"prompt" => "x", "tools" => ["gone.tool"]})
      view = ctx.conns.admin |> open(workflow) |> chip("tools")

      assert has_element?(
               view,
               "[data-testid=ai-pick-card][data-name='gone.tool'] [data-testid=ai-pick-gone]"
             )

      view |> element("[data-testid=ai-pick-add]") |> render_click()
      row = view |> element("[data-testid=ai-pick-row]:first-of-type")
      render_click(row, %{"name" => "made.up"})
      assert settings(view, workflow)["tools"] == ["gone.tool"]

      view |> element("[data-testid=ai-pick-drop]") |> render_click()
      assert settings(view, workflow)["tools"] == []
    end
  end

  defp search(view, text) do
    view |> element("[data-testid=ai-pick-search]") |> render_change(%{"picks_q" => text})
    view
  end

  describe "the Skills" do
    defp skill!(ctx, title, live?, kept \\ %{}) do
      slug = title |> String.downcase() |> String.replace(" ", "-")

      skill =
        MishkaAutomation.create_skill!(
          Map.merge(kept, %{
            title: title,
            files: [
              %{
                path: "SKILL.md",
                text: "---\nname: #{slug}\ndescription: When #{title} is asked.\n---\nWrite so."
              }
            ]
          }),
          ctx.opts
        )

      if live?, do: MishkaAutomation.skill_go_live!(skill, 1, %{unchecked: true}, ctx.opts)
      slug
    end

    test "are the site's live ones, searched, picked and removed, for both", ctx do
      slug = skill!(ctx, "House style", true)
      _draft = skill!(ctx, "Not yet live", false)

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = conn |> open(workflow) |> chip("skills")
        assert text(view, "[data-testid=step-knowledge-reads]") == @lessons
        view |> element("[data-testid=ai-pick-add]") |> render_click()

        rows = names(view, "[data-testid=ai-pick-row]")
        assert slug in rows
        refute "not-yet-live" in rows

        search(view, "house STYLE")
        assert names(view, "[data-testid=ai-pick-row]") == [slug]

        assert text(view, "[data-testid=ai-pick-row] [data-testid=ai-pick-tokens]") =~
                 "in every call"

        view |> element("[data-testid=ai-pick-row]") |> render_click()
        assert %{"skills" => [^slug], "prompt" => "Write about it"} = settings(view, workflow)
        assert text(view, "#step-chip-skills") == "Skills 1"

        assert text(view, "[data-testid=ai-pick-card] [data-testid=ai-pick-tokens]") =~
                 "in every call"

        assert render(view) =~ "goes with every call of this step"

        view |> element("[data-testid=ai-pick-drop]") |> render_click()
        assert settings(view, workflow)["skills"] == []
      end)
    end
  end

  test "a skill kept for other workflows is listed, says so and cannot be picked", ctx do
    shop = create_project!(%{name: "Shop"}, ctx.opts)
    slug = skill!(ctx, "Shop voice", true, %{who: :projects, project_ids: [shop.id]})
    workflow = workflow!(ctx, "ai.generate")
    view = ctx.conns.admin |> open(workflow) |> chip("skills")
    view |> element("[data-testid=ai-pick-add]") |> render_click()
    search(view, "shop voice")

    row = "[data-testid=ai-pick-row][data-name='#{slug}']"
    assert text(view, row) =~ "Kept for other workflows"
    assert has_element?(view, row <> "[disabled]")

    # The publish dialog says it in whole sentences.
    using = Map.put(@settings["ai.generate"], "skills", [slug])
    view = open(ctx.conns.admin, workflow!(ctx, "ai.generate", using))
    render_hook(view, "stage_publish", %{})
    waits = text(view, "[data-testid=publish-waits]")
    assert waits =~ ~s("Shop voice" is kept for other workflows.)
    refute waits =~ ".."
  end

  describe "Add notes and lessons, and Write memory" do
    test "are off until a person turns them on, and say what the step reads and writes", ctx do
      {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)
      {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = conn |> open(workflow) |> chip("skills")
        form = "#" <> form_id(view, "step-notes")
        assert text(view, "[data-testid=step-knowledge-reads]") == @lessons
        assert text(view, "[data-testid=step-knowledge-writes]") == "Nothing"
        refute has_element?(view, "#{form} [name='form[about]']")
        refute has_element?(view, "#{form} [name='form[keep_scope]']")

        type(view, %{"notes_on" => "true"}, "step-notes")
        assert text(view, "[data-testid=step-knowledge-reads]") =~ "Every memory"
        assert text(view, "[data-testid=step-knowledge-writes]") == "Nothing"

        type(view, %{"about" => " {{input.topic}} ", "limit" => "3"}, "step-notes")

        view
        |> element("#{form} [id^=multi-select-][id$=-memory_ids]")
        |> render_hook("relation_toggle", %{
          "filter" => "memory_ids",
          "id" => memory.id,
          "label" => "Site"
        })

        assert text(view, "[data-testid=step-knowledge-reads]") =~ to_string(memory.name)

        type(view, %{"keep_on" => "true"}, "step-notes")
        type(view, %{"keep_scope" => "workflow"}, "step-notes")
        assert text(view, "[data-testid=step-knowledge-writes]") == "Its project's memory"

        assert %{
                 "prompt" => "Write about it",
                 "notes" => %{
                   "on" => true,
                   "about" => "{{input.topic}}",
                   "limit" => 3,
                   "memory_ids" => [id]
                 },
                 "keep" => %{"on" => true, "scope" => "workflow"}
               } = settings(view, workflow)

        assert id == memory.id
        assert wrong(ctx, workflow) == []

        # A number out of its bounds is said under its box and what was saved stands.
        type(view, %{"limit" => "11"}, "step-notes")
        assert settings(view, workflow)["notes"]["limit"] == 3

        type(view, %{"notes_on" => "false"}, "step-notes")
        assert %{"on" => false, "limit" => 3} = settings(view, workflow)["notes"]
        assert text(view, "[data-testid=step-knowledge-reads]") == @lessons
      end)
    end

    test "an agent's lines say its tools for the side that is off; a comparison has no switch",
         ctx do
      settings = %{"prompt" => "Tidy", "keep" => %{"on" => true}}
      view = ctx.conns.admin |> open(workflow!(ctx, "ai.agent", settings)) |> chip("skills")

      assert text(view, "[data-testid=step-knowledge-reads]") ==
               @lessons <> ", and what its tools read"

      assert text(view, "[data-testid=step-knowledge-writes]") == "Its project's memory"

      view = ctx.conns.admin |> open(workflow!(ctx, "ai.compare")) |> chip("skills")
      refute has_element?(view, "[data-testid=ai-step-notes]")
      assert text(view, "[data-testid=step-knowledge-reads]") == "Nothing"
    end
  end

  test "a skill says what its SKILL.md adds to each call, apart from its other files", ctx do
    instructions = "---\nname: long-posts\ndescription: A long post.\n---\nRead examples/good.md."
    example = String.duplicate("A good sentence. ", 40)

    skill =
      MishkaAutomation.create_skill!(
        %{
          title: "Long posts",
          files: [
            %{path: "SKILL.md", text: instructions},
            %{path: "examples/good.md", text: example}
          ]
        },
        ctx.opts
      )

    MishkaAutomation.skill_go_live!(skill, 1, %{unchecked: true}, ctx.opts)
    sent = MishkaAutomation.Skills.tokens(instructions)
    asked = MishkaAutomation.Skills.tokens(example)

    assert %{tokens: ^sent, more: ^asked} =
             :skills
             |> Shelf.read(ctx.site.id, ctx.admin)
             |> Enum.find(&(&1.name == "long-posts"))

    assert %{call_tokens: ^sent, tokens: all} =
             ctx.site.id
             |> MishkaAutomation.Skills.library()
             |> Map.fetch!(:cards)
             |> Enum.find(&(&1.id == "long-posts"))

    assert all == sent + asked
  end

  describe "what the chips read" do
    test "is six queries for the Prompt, one for the skills and one for the tools",
         ctx do
      made = for n <- 1..3, do: skill!(ctx, "Style #{n}", true)
      site = ctx.site.id

      {offers, asked} = MishkaAutomation.Test.Case.queries(fn -> Offers.read(site) end)
      assert {length(offers.models), length(asked)} == {2, 6}

      {skills, asked} =
        MishkaAutomation.Test.Case.queries(fn -> Shelf.read(:skills, site, ctx.admin) end)

      # A package's skills are listed too, whatever their number: a step may load them as well.
      packaged = Enum.map(MishkaAutomation.Skills.plugins(), & &1.slug)
      assert Enum.map(skills, & &1.name) == Enum.sort(made ++ packaged)
      assert [_] = asked
      assert Enum.all?(skills, &(&1.tokens > 0))

      # The node keeps the hub's rules in memory: its first read of them, and the one after another
      # test changed All sites' rules, is not the shelf's.
      _kept = Rules.of(site, {:workflow, ctx.admin})

      {[_tool | _more], asked} =
        MishkaAutomation.Test.Case.queries(fn -> Shelf.read(:tools, site, ctx.admin) end)

      assert asked == ["mishka_automation_hub_servers"]
    end

    # A skill turned off says "This site, turned off" with invisible marks round the first words.
    test "finds a skill by the words its card shows", ctx do
      slug = skill!(ctx, "Resting style", true)
      shelf = Shelf.read(:skills, ctx.site.id, ctx.admin)
      off = Enum.map(shelf, &%{&1 | source: "\u2068#{&1.source}\u2069, turned off"})

      for typed <- ["resting site, turned", "resting \u2068This site\u2069, turned off"] do
        assert [%{name: ^slug}] = Shelf.found(off, typed)
      end
    end

    test "says which tool the site never allows in a workflow", ctx do
      {:ok, _rule} = MishkaAutomation.block_step("runtime:page:*", "A person does it.", opts(ctx))
      shelf = Shelf.read(:tools, ctx.site.id, ctx.admin)

      assert %{held: :blocked} = Enum.find(shelf, &(&1.name == "runtime:page:read"))
      assert %{held: nil} = Enum.find(shelf, &(&1.name == "runtime:component:read"))

      # It cannot be picked, and one picked before says why its model never sees it.
      workflow = workflow!(ctx, "ai.agent", %{"prompt" => "x", "tools" => ["runtime:page:read"]})
      view = ctx.conns.admin |> open(workflow) |> chip("tools")
      assert text(view, "[data-testid=ai-pick-held]") =~ "Blocked by a rule"
    end

    test "says which tool the workflow's owner may not use, on its card", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      workflow =
        ctx
        |> workflow!("ai.agent", %{"prompt" => "x", "tools" => ["knowledge.search"]})
        |> Ash.Changeset.for_update(:hand_over, %{owner_id: owner.id}, tenant: ctx.site.id)
        |> Ash.update!(authorize?: false)

      view = ctx.conns.admin |> open(workflow) |> chip("tools")
      assert text(view, "[data-testid=ai-pick-owner]") =~ "The workflow's owner may not use it"

      own = workflow!(ctx, "ai.agent", %{"prompt" => "x", "tools" => ["knowledge.search"]})
      view = ctx.conns.admin |> open(own) |> chip("tools")
      refute has_element?(view, "[data-testid=ai-pick-owner]")
    end

    test "is what the step cost a run lately, in two queries, for who may read what is spent",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      usual = &SpendPage.usual(workflow.id, "ask", ctx.site.id, &1)
      assert {nil, [_runs]} = MishkaAutomation.Test.Case.queries(fn -> usual.(ctx.admin) end)

      refute has_element?(open(ctx.conns.admin, workflow), "[data-testid=ai-job-cost]")

      workflow =
        workflow!(ctx, "ai.generate")
        |> then(
          &MishkaAutomation.save_draft!(
            &1,
            put_in(&1.draft, ["steps", Access.at(0), "sandbox"], %{"mode" => "run"}),
            ctx.opts
          )
        )

      for _run <- 1..2 do
        AI.expect_call(ctx.stand_in, {:text, "Tea.", usage: %{in: 10, out: 4}})
        try!(ctx, workflow)
      end

      Repo.query!("UPDATE mishka_automation_usages SET cost = 0.03, cost_from = 'price_list'")
      usual = &SpendPage.usual(workflow.id, "ask", ctx.site.id, &1)

      assert {%{"runs" => 2, "unpriced" => 0}, [_runs, _sums]} =
               MishkaAutomation.Test.Case.queries(fn -> usual.(ctx.admin) end)

      assert usual.(create_user!(site_id: ctx.site.id, email: "reads-nothing@example.com")) == nil

      for_each_person(ctx, fn conn ->
        assert text(open(conn, workflow), "[data-testid=ai-job-cost]") == "about $0.03 a run"
      end)
    end
  end

  describe "Checks" do
    test "Standard and Light are the step's packs on that profile, and which is on is pressed",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      view = ctx.conns.admin |> open(workflow) |> chip("checks")
      refute has_element?(view, "[data-testid=step-checks] [aria-pressed=true]")

      view |> element("#step-checks-set-standard") |> render_click()
      render_async(view)

      assert [%{"check" => "pack:content", "options" => %{"profile" => "standard"}}] =
               checks(view, workflow)

      assert has_element?(view, "#step-checks-set-standard[aria-pressed=true]")
      running = "[data-testid=step-checks-running]"
      assert text(view, running) =~ ~r/Content: \d+ of \d+ checks run on Standard\./

      view |> element("#step-checks-set-light") |> render_click()
      render_async(view)

      assert [%{"check" => "pack:content", "options" => %{"profile" => "light"}}] =
               checks(view, workflow)

      assert has_element?(view, "#step-checks-set-light[aria-pressed=true]")
      assert text(view, running) =~ ~r/Content: \d+ of \d+ checks run on Light\./
      assert found(ctx, workflow, :error) == []
    end

    # The form posts `checks[_empty]` beside its rows, and alone once the last is taken away.
    test "a check is added, filled in and taken away in its form", ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = conn |> open(workflow) |> chip("checks")
        assert has_element?(view, "input[type=hidden][name='form[checks][_empty]']")

        add_check(view)

        # The form's own light colours turn dark with the builder: its box, its heading and its Add.
        ground = "[data-testid=step-checks] [data-role=automation-form-ground]"
        assert has_element?(view, ground <> " [phx-click=add_nested]", "+ Add a check")
        assert has_element?(view, ground, "Checks of this step only")
        assert has_element?(view, ground <> " [role=group]", "Check")
        type(view, %{"checks" => %{"0" => %{"value" => "tea"}}}, "step-checks")
        assert checks(view, workflow) in [nil, []]
        assert has_element?(view, "[name='form[checks][0][value]']", "tea")

        pick_check(view, 0, "holds")
        assert [%{"when_fails" => "hold"} = tea] = checks(view, workflow)
        assert inspect(tea) =~ "tea"

        add_check(view)
        pick_check(view, 1, "words_most")

        type(
          view,
          %{"checks" => %{"1" => %{"value" => "60", "when_fails" => "note"}}},
          "step-checks"
        )

        assert [^tea, %{"when_fails" => "note"} = words] = checks(view, workflow)

        remove_check(view, 0)
        assert checks(view, workflow) == [words]
        remove_check(view, 0)
        assert checks(view, workflow) in [nil, []]

        add_check(view)
        type(view, %{"checks" => %{"0" => %{"value" => "again"}}}, "step-checks")
        assert has_element?(view, "[name='form[checks][0][value]']", "again")
      end)
    end

    test "a word where a number belongs is said at the checks, kept and named by the Audit",
         ctx do
      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.generate")
        view = conn |> open(workflow) |> chip("checks")
        add_check(view)
        pick_check(view, 0, "letters_most")
        type(view, %{"checks" => %{"0" => %{"value" => "sixty"}}}, "step-checks")
        assert view |> render() |> unmarked() =~ "Check 1: It needs a number, such as 60."

        assert [%{"check" => "rule.length", "options" => %{"most" => "sixty"}}] =
                 checks(view, workflow)

        assert [%{message: message} | _more] = found(ctx, workflow, :error)
        name = ~s("Has at most this many letters" does not say enough yet. It needs a number)
        assert unmarked(message) =~ name

        # A reload shows what was typed.
        view = conn |> open(workflow) |> chip("checks")
        assert has_element?(view, "[name='form[checks][0][value]']", "sixty")

        type(view, %{"checks" => %{"0" => %{"value" => "60"}}}, "step-checks")
        refute view |> render() |> unmarked() =~ "It needs a number"
      end)
    end

    test "a row that says too little is kept and the Audit names it", ctx do
      workflow = workflow!(ctx, "ai.generate")
      short = %{"check" => "rule.length", "options" => %{"path" => "output.text"}}
      [step] = workflow.draft["steps"]
      draft = %{workflow.draft | "steps" => [Map.put(step, "checks", [short])]}
      saved = MishkaAutomation.save_draft!(workflow, draft, actor: ctx.admin, tenant: ctx.site.id)

      assert [%{message: message} | _more] = found(ctx, saved, :error)
      assert MishkaCmsCore.Localized.unmark(message) =~ "does not say enough yet"
    end
  end

  defp add_check(view),
    do: view |> element("[phx-click=add_nested][phx-value-field=checks]") |> render_click()

  defp remove_check(view, at) do
    view
    |> element("[phx-click=remove_nested][phx-value-field=checks][phx-value-index='#{at}']")
    |> render_click()
  end

  defp pick_check(view, at, key) do
    view
    |> element("[id^='search-select-step-checks-ask'][id$='-checks.#{at}.rule']")
    |> render_hook("relation_select", %{
      "filter" => "checks.#{at}.rule",
      "id" => key,
      "label" => key
    })
  end

  # The checks of the saved step.
  defp checks(view, workflow) do
    _settings = settings(view, workflow)

    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    hd(saved.draft["steps"])["checks"]
  end

  describe "the models it compares" do
    test "are two or three: one alone is said under the field, a fourth is not offered or taken",
         ctx do
      [first, second] = Enum.map(ctx.models, fn {_name, model} -> "model:" <> model.id end)

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.compare")
        view = open(conn, workflow)

        view |> chip_off("job:hardest") |> settings(workflow)
        assert inspector_text(view) =~ "Compare two or three models."
        refute has_element?(view, "[data-role=gervaz-relation-list]"), "a removal opened the list"
        assert settings(view, workflow)["candidates"] == [%{"job" => "writing"}]

        focus(view)
        view |> option(first) |> render_click()
        refute inspector_text(view) =~ "two or three models."
        assert has_element?(view, "[data-role=gervaz-relation-list]"), "a pick shut the list"

        listed = in_order(view)
        view |> option(second) |> render_click()
        assert length(settings(view, workflow)["candidates"]) == 3
        # The pick joins the picked rows, which lead gervaz's list; the others stay as they were.
        assert in_order(view) -- [second] == listed -- [second], "the last pick moved the others"
        assert options(view) == Enum.sort(listed), "the last pick took rows out of the open list"

        focus(view)
        assert options(view) == Enum.sort(["job:writing", first, second])

        view |> option(first) |> render_click(%{"id" => "job:default", "label" => "Default"})
        assert length(settings(view, workflow)["candidates"]) == 3

        view |> option(second) |> render_click()
        assert length(settings(view, workflow)["candidates"]) == 2
        assert "job:default" in options(view)
      end)
    end

    test "keep their places in the open list while they are picked and taken off", ctx do
      ids = Enum.map(ctx.models, fn {_name, model} -> "model:" <> model.id end)

      for_each_person(ctx, fn conn ->
        workflow = workflow!(ctx, "ai.compare", %{"prompt" => "", "candidates" => []})
        view = open(conn, workflow)
        focus(view)
        listed = in_order(view)
        assert [_, _, _, _ | _] = listed

        view |> option(List.last(listed)) |> render_click()
        focus(view)
        opened = in_order(view)
        assert hd(opened) == List.last(listed), "the pick leads the list opened again"

        view |> option(hd(opened)) |> render_click()
        assert in_order(view) == opened, "a pick taken off moved the rows"

        view |> option(hd(opened)) |> render_click()
        assert in_order(view) == opened, "a pick moved the rows"
        assert Enum.all?(ids, &(&1 in opened))
      end)
    end

    defp chip_off(view, value) do
      view
      |> element("[data-role=gervaz-multi-selected] [phx-value-id='#{value}']")
      |> render_click()

      view
    end

    defp focus(view) do
      view
      |> element("#multi-select-step-setup-ask-candidates")
      |> render_hook("relation_focus", %{"filter" => "candidates"})
    end

    defp option(view, value),
      do: element(view, "[data-role=gervaz-relation-list] [phx-value-id='#{value}']")

    defp options(view), do: view |> in_order() |> Enum.sort()

    defp in_order(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=gervaz-relation-list] [role=option]")
      |> LazyHTML.attribute("phx-value-id")
    end

    defp inspector_text(view), do: text(view, "[data-testid=ai-step-inspector]")
  end

  describe "the judge" do
    test "is said to grade its own work as soon as a candidate is picked", ctx do
      AI.provider!(
        ctx.stand_in,
        [job: "judge", models: ["judge-model"], fallback: false] ++ ctx.opts
      )

      AI.provider!(
        ctx.stand_in,
        [job: "writing", models: ["writing-model"], fallback: false] ++ ctx.opts
      )

      workflow =
        workflow!(ctx, "ai.compare", %{
          "prompt" => "A title",
          "candidates" => [%{"job" => "writing"}, %{"job" => "default"}]
        })

      view = open(ctx.conns.admin, workflow)
      assert text(view, "[data-testid=ai-judge-model]") == "judge-model"
      refute has_element?(view, "[data-testid=ai-judge-clash]")

      [judge] =
        for job <- MishkaAutomation.ModelJob |> Ash.read!(tenant: ctx.site.id, authorize?: false),
            job.job == "judge",
            do: job.model_id

      pick(view, %{
        candidates: ["job:writing", "model:" <> judge]
      })

      assert text(view, "[data-testid=ai-judge-clash]") =~ "grades its own work"
    end

    test "clashing with a candidate is said again when the step is opened again, and by the Audit",
         ctx do
      one_job = &([job: &1, models: [&1 <> "-model"], fallback: false] ++ ctx.opts)
      for job <- ["judge", "writing"], do: AI.provider!(ctx.stand_in, one_job.(job))

      %{model_id: judge} =
        MishkaAutomation.ModelJob
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.find(&(&1.job == "judge"))

      clashes = [
        {"model:" <> judge, "grades its own work"},
        {"job:judge", "The judge job judges"}
      ]

      for conn <- [ctx.conns.master, ctx.conns.admin], {clashing, said} <- clashes do
        workflow = workflow!(ctx, "ai.compare", %{"prompt" => "", "candidates" => []})
        view = open(conn, workflow)

        for picked <- ["job:writing", clashing] do
          focus(view)
          view |> option(picked) |> render_click()
        end

        assert text(view, "[data-testid=ai-judge-clash]") =~ said
        assert [_, _] = String.split(inspector_text(view), said), "said once"
        assert length(settings(view, workflow)["candidates"]) == 2

        view = open(conn, workflow)
        assert text(view, "[data-testid=ai-judge-clash]") =~ said

        render_hook(view, "set_rail_tab", %{"tab" => "audit"})
        render_async(view)
        assert render_async(view) =~ "Its judge would grade its own work"
      end

      complete = %{
        "prompt" => "A title",
        "candidates" => [%{"job" => "writing"}, %{"job" => "judge"}]
      }

      workflow = workflow!(ctx, "ai.compare", complete)
      assert Enum.any?(wrong(ctx, workflow), &(&1.message =~ "The judge job judges"))
      refute Enum.any?(found(ctx, workflow, :warning), &(&1.rule == "ai_judge"))
    end
  end

  describe "the Sandbox" do
    test "offers the call for real and says it costs money, and answers with a label", ctx do
      workflow = workflow!(ctx, "ai.classify")
      view = ctx.conns.admin |> open(workflow) |> chip("sandbox")

      assert has_element?(view, "option[value=record]", "Write it down, call no model")
      assert has_element?(view, "option[value=run]", "costs money")

      type(view, %{"mode" => "run"}, "step-sandbox")
      render(view)
      assert text(view, "[data-testid=sandbox-ready]") =~ "counts against the site's budgets"
      type(view, %{"mode" => "answer"}, "step-sandbox")

      for label <- ~w(refund question unsure refused error),
          do: assert(has_element?(view, "option[value=#{label}]"), label)
    end

    test "a workflow saved here builds, is written down in a try, and calls the model for real",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      view = open(ctx.conns.admin, workflow)
      type(view, %{"prompt" => "Write about {{input.topic}}", "max_tokens" => "200"})

      definition = session(workflow).document |> MishkaAutomationWeb.Builder.Document.to_draft()
      assert {:ok, built} = MishkaAutomation.Workflow.Draft.definition(definition)
      assert {:ok, _definition} = Definition.builder(built)

      run = try!(ctx, workflow)
      assert run.data["steps"]["ask"]["output"]["recorded"]
      refute_received {:ai_stand_in, _port, _seen}

      view |> chip("sandbox") |> type(%{"mode" => "run"}, "step-sandbox") |> settings(workflow)
      AI.expect_call(ctx.stand_in, {:text, "All about tea.", usage: %{in: 10, out: 4}})
      run = try!(ctx, workflow)
      assert run.data["steps"]["ask"]["output"]["text"] == "All about tea."
      AI.assert_asked(ctx.stand_in)
    end

    test "a try that calls the model for real says so before, on the canvas and on One run",
         ctx do
      workflow = workflow!(ctx, "ai.generate")
      window = "[data-testid=builder-preview-window]"
      view = open(ctx.conns.admin, workflow)

      render_hook(view, "preview_toggle", %{})
      assert text(view, window) =~ "nothing is published, sent or paid"
      leave(view, workflow)

      kept = try!(ctx, workflow)
      one_run = run_page(ctx, kept)
      assert text(one_run, "[data-testid=run-panel]") =~ "Nothing left the site"
      refute has_element?(one_run, "[data-testid=run-for-real]")

      draft = put_in(workflow.draft, ["steps", Access.at(0), "sandbox"], %{"mode" => "run"})
      workflow = MishkaAutomation.save_draft!(workflow, draft, ctx.opts)
      AI.expect_call(ctx.stand_in, {:text, "All about tea.", usage: %{in: 10, out: 4}})
      real = try!(ctx, workflow)

      for_each_person(ctx, fn conn ->
        view = open(conn, workflow)
        view |> element("[data-testid=run-log-expand]") |> render_click()
        render_async(view)
        assert text(view, "[data-testid=run-panel-held]") =~ "1 step really called its model"

        render_hook(view, "preview_toggle", %{})
        said = text(view, window)
        assert said =~ ~s("Ask" really calls its model, which may cost money)
        assert said =~ "Every other outside action is only written down"
        refute said =~ "nothing is published, sent or paid"
        leave(view, workflow)
      end)

      one_run = run_page(ctx, real)
      said = text(one_run, "[data-testid=run-panel]")
      assert said =~ "A model was really called, which may cost money"
      assert said =~ ~s("Ask" really called its model)
      assert said =~ "Every other outside action was only written down"
      refute said =~ "Nothing left the site"
    end
  end

  # The next person holds the draft, not watches it, once the one before has left.
  defp leave(view, workflow) do
    GenServer.stop(view.pid)
    DocumentSession.close(session(workflow).token)
  end

  defp run_page(ctx, run) do
    {:ok, view, _html} = live(ctx.conns.admin, Routes.run_path(run.id))
    render_async(view)
    view
  end

  defp try!(ctx, workflow) do
    run =
      start_run!(
        %{workflow_id: workflow.id, input: %{"topic" => "tea"}, sandbox: true},
        ctx.opts
      )

    drain()
    Ash.get!(MishkaAutomation.Run, run.id, tenant: ctx.site.id, authorize?: false)
  end
end
