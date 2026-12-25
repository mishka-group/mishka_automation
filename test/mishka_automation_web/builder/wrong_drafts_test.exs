# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WrongDraftsTest do
  @moduledoc """
  A draft somebody wrote wrongly, at every door of the builder: the Code view refuses it with a
  sentence that names the part and the field and leaves the session as it was, for the page, a
  second window, another person and an agent; and one that is stored all the same opens, is said by
  the check, is tried and mended, and is never published.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaAutomation.Test.WrongDrafts
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.{Code, Document, Preview, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{AgentAccess, DocumentSession, Graph}
  alias MishkaCmsBuilder.States.EditorSessionState

  @agent %{shared: %{hub: %{client_name: "Claude Code"}}}
  @try "[data-testid=builder-preview-window]"

  setup :serve_localhost!

  setup %{site: site} do
    master = create_admin("wrong-drafts@example.com")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: master, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Wrong", project_id: project.id, draft: draft()},
        actor: master,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      workflow: workflow,
      project: project,
      master: master,
      admin: admin,
      conns: %{
        master: log_in(build_conn_for_host(), master),
        admin: log_in(build_conn_for_host(), admin)
      }
    }
  end

  defp open(conn, workflow, opts \\ []) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, opts))
    render_async(view)
    view
  end

  defp code_applied(view, draft) do
    render_hook(view, "code_apply", %{"text" => JSON.encode!(draft)})
    view |> render() |> unmarked() |> shown()
  end

  defp shown(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text()

  defp agent_draft(ctx, draft) do
    stamp = Ash.get!(Workflow, ctx.workflow.id, action: :read_any, authorize?: false)

    Agent
    |> Ash.ActionInput.for_action(
      :draft,
      %{id: ctx.workflow.id, draft: draft, stamp: stamp.draft_revision},
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: @agent
    )
    |> Ash.run_action()
  end

  # As an older version or another program left it: written past the doors that refuse it now.
  defp stored!(workflow, draft),
    do: Ash.Seed.update!(workflow, %{draft: draft, draft_problems: DraftChange.problems(draft)})

  defp reread(workflow), do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)

  describe "a draft that comes in" do
    test "the Code view refuses each block of the wrong kind and each value not allowed" do
      {:ok, graph} = draft() |> Document.to_graph() |> Graph.builder()
      document = Graph.dump(graph)

      for {path, value, part, words} <- wrong_kinds() ++ not_allowed() do
        text = path |> wrong_draft(value) |> JSON.encode!()
        assert {:error, [_one | _more] = found} = Code.from_code(text, document, %{})
        said = Enum.map(found, &unmarked(to_string(&1.message)))

        assert Enum.any?(said, &(&1 =~ words and &1 =~ (part || ""))),
               "#{inspect(path)} #{inspect(value)} says #{inspect(said)}"
      end
    end

    test "a start's settings are read as its step's: not allowed is refused, none yet is not" do
      {:ok, graph} = draft() |> Document.to_graph() |> Graph.builder()
      document = Graph.dump(graph)
      starts = &wrong_draft(["triggers"], [%{"type" => "schedule", "settings" => &1}])
      read = &Code.from_code(JSON.encode!(starts.(&1)), document, %{})

      assert {:error, [%{message: message}]} = read.(%{"cron" => "nope"})
      assert unmarked(message) =~ "Trigger 1"
      assert {:ok, _read} = read.(%{})
      assert {:ok, _read} = read.(%{"cron" => "0 2 * * *", "timezone" => "Etc/UTC"})
    end

    test "an agent's whole draft is refused with the same words, and nothing is kept", ctx do
      {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, ctx.workflow, ctx.admin)
      kept = reread(ctx.workflow).draft

      for {path, value, part, words} <- wrong_kinds() ++ not_allowed() do
        assert {:error, error} = agent_draft(ctx, wrong_draft(path, value))
        said = error |> Exception.message() |> unmarked()
        assert said =~ words and said =~ (part || ""), "#{inspect(path)} says #{said}"
      end

      assert reread(ctx.workflow).draft == kept
    end

    test "a save, a new workflow and an import refuse a value of the wrong kind", ctx do
      opts = [actor: ctx.master, tenant: ctx.site.id]

      for {path, value, part, words} <- wrong_kinds() do
        draft = wrong_draft(path, value)
        named = %{name: "Import", project_id: ctx.project.id, draft: draft}

        for came_in <- [
              MishkaAutomation.save_draft(ctx.workflow, draft, opts),
              MishkaAutomation.create_workflow(named, opts)
            ] do
          assert {:error, error} = came_in, inspect(path)
          said = error |> Exception.message() |> unmarked()
          assert said =~ words and said =~ (part || ""), "#{inspect(path)} says #{said}"
        end
      end
    end

    test "no change on the canvas leaves a value of the wrong kind", ctx do
      open(ctx.conns.master, ctx.workflow)
      %{token: token, document: document} = session(ctx.workflow)

      for {id, path, value} <- [
            {"wait", ["sandbox"], "run"},
            {"wait", ["checks"], "rule.length"},
            {"main", ["rules"], "run"},
            {"trigger", ["trigger", "settings"], "run"},
            {"trigger", ["trigger"], "manual"}
          ] do
        op = %{"kind" => "set_data", "id" => id, "path" => path, "value" => value}
        assert {:error, "" <> _said} = DocumentSession.apply_op(token, op, actor: ctx.master)
      end

      assert session(ctx.workflow).document == document
    end
  end

  describe "a refused Apply" do
    for {name, path, value, words} <- [
          {"a limit below zero", ["limits", "max_cost"], -1, "Max cost must be from 0"},
          {"a sandbox in one word", ["steps", 0, "sandbox"], "run",
           "Sandbox must be a JSON object"}
        ] do
      @path path
      @value value
      @words words

      test "#{name} leaves the session as it was, for every window and person", ctx do
        wrong = wrong_draft(@path, @value)
        view = open(ctx.conns.master, ctx.workflow, view: "code")
        before = session(ctx.workflow)

        assert code_applied(view, wrong) =~ @words
        now = session(ctx.workflow)
        assert now.document == before.document
        assert now.past == before.past
        assert now.dirty? == before.dirty?

        for conn <- [ctx.conns.master, ctx.conns.master, ctx.conns.admin] do
          again = open(conn, ctx.workflow)
          assert has_element?(again, "[id*=wait]")
          render_hook(again, "preview_toggle", %{})
          assert Process.alive?(again.pid)
        end

        {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, ctx.workflow, ctx.admin)
        assert {:error, _refused} = agent_draft(ctx, wrong)
        assert open(ctx.conns.master, ctx.workflow)
        assert reread(ctx.workflow).draft["steps"] |> hd() |> Map.get("sandbox") == nil
      end
    end
  end

  describe "a broken draft that is stored" do
    test "opens, is tried and is refused a publish, whatever is wrong with it", ctx do
      opts = [actor: ctx.master, tenant: ctx.site.id]

      # A group has its place from the canvas, the run mode is the workflow's own, and a part holds no
      # key its shape does not know: these open mended.
      for {path, value, _part, words} <- wrong_kinds() ++ not_allowed(),
          List.last(path) not in ~w(x run_mode needs on_error) do
        workflow = stored!(ctx.workflow, wrong_draft(path, value))
        assert {:ok, %{document: graph}} = Document.load(%{id: workflow.id, actor: ctx.master})
        document = Graph.dump(graph)
        document_ctx = %{id: workflow.id, actor: ctx.master, site_id: ctx.site.id}

        said =
          document
          |> Document.problems(document_ctx)
          |> Enum.map(&unmarked(to_string(&1.message)))

        assert Enum.any?(said, &(&1 =~ words)), "#{inspect(path)} says #{inspect(said)}"
        assert Document.marks(document, document_ctx) == %{}

        assert %{input_rows: _rows} =
                 Preview.defaults(%{resource_id: workflow.id, document: graph})

        draft = Document.to_draft(document)
        refute draft |> Ready.lines(site_id: ctx.site.id) |> Enum.any?(&(&1.text == ""))
        assert %{model: [], outside: []} = Ready.for_real(draft)

        assert {:error, _refused} = MishkaAutomation.go_live(workflow, %{note: "Now"}, opts)
        assert is_nil(reread(workflow).live_version_id)
      end
    end

    test "opens on the page at its step, a try says what to mend, and the mend is saved", ctx do
      draft =
        draft()
        |> put_wrong(["steps", 0, "sandbox"], "run")
        |> put_wrong(["limits"], "run")
        |> put_wrong(["groups", 1, "rules"], "run")

      workflow = stored!(ctx.workflow, draft)

      view = open(ctx.conns.master, workflow, step: "wait")
      render_hook(view, "preview_toggle", %{})
      refute has_element?(view, @try)
      assert view |> render() |> unmarked() |> shown() =~ "Sandbox must be a JSON object"

      code = open(ctx.conns.master, workflow, view: "code")
      assert shown(render(code)) =~ ~s("sandbox": "run")

      # What a person did not touch is kept as it was, and still said.
      %{token: token} = session(workflow)
      op = %{"kind" => "rename", "id" => "rest", "label" => "Rest a while"}
      assert {:ok, changed} = DocumentSession.apply_op(token, op, actor: ctx.master)

      assert {:ok, %{problems: problems}} =
               Document.save(Graph.dump(changed.document), %{
                 id: workflow.id,
                 actor: ctx.master,
                 stamp: changed.stamp
               })

      assert Enum.any?(problems, &(unmarked(&1.message) =~ "Sandbox must be a JSON object"))
      kept = reread(workflow).draft
      assert %{"limits" => "run", "steps" => [%{"sandbox" => "run"}, rest]} = kept
      assert rest["name"] == "Rest a while"

      assert code_applied(code, put_wrong(draft(), ["steps", 0, "sandbox"], %{"mode" => "run"})) =~
               "Applied"

      refute Document.saved_draft(session(workflow).document)["limits"] == "run"
    end

    test "a part's own code shows the value, and mends it by leaving it out", ctx do
      workflow = stored!(ctx.workflow, wrong_draft(["steps", 0, "sandbox"], "run"))
      open(ctx.conns.master, workflow)
      document = Graph.dump(session(workflow).document)
      target = {:node, "wait"}

      assert {:ok, text} = Code.part_code(target, document, %{})
      assert text =~ ~s("sandbox": "run")
      assert {:error, [%{message: message}]} = Code.from_part_code(target, text, document, %{})
      assert unmarked(message) =~ "Sandbox must be a JSON object"

      mended = text |> JSON.decode!() |> Map.delete("sandbox") |> JSON.encode!()
      assert {:ok, ops} = Code.from_part_code(target, mended, document, %{})

      assert {:ok, now} =
               DocumentSession.apply_ops(session(workflow).token, ops, "Mended",
                 actor: ctx.master
               )

      refute now.document |> Document.saved_draft() |> get_in(["steps", Access.at(0), "sandbox"])
    end

    test "the workflow's own page stays up", ctx do
      for draft <- together(wrong_kinds() ++ not_allowed()),
          tab <- ~w(overview versions settings) do
        workflow = stored!(ctx.workflow, draft)

        assert {:ok, view, _html} =
                 live(ctx.conns.master, Routes.workflow_path(workflow.id, tab))

        assert shown(render_async(view)) =~ "Wrong"
      end
    end
  end

  # The rows in as few drafts as hold them all: none has two whose places are in each other.
  defp together(rows) do
    rows
    |> Enum.reduce([], &joined/2)
    |> Enum.map(&elem(&1, 1))
  end

  defp joined({path, value, _part, _words}, []), do: [{[path], wrong_draft(path, value)}]

  defp joined({path, value, _part, _words} = row, [{paths, draft} = first | rest]) do
    case Enum.any?(paths, &within?(&1, path)) do
      true -> [first | joined(row, rest)]
      false -> [{[path | paths], put_wrong(draft, path, value)} | rest]
    end
  end

  defp within?(one, other), do: List.starts_with?(one, other) or List.starts_with?(other, one)
end
