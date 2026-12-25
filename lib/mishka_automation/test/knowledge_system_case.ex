# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeSystemCase do
  @moduledoc """
  The contract of a memory system (`MishkaAutomation.Knowledge.System`) as one `use` line in a
  developer's own suite: Knowledge's search suite, run on memories kept in that system.

      defmodule MyExtension.QdrantSystemTest do
        use MishkaAutomation.Test.KnowledgeSystemCase, module: MyExtension.Knowledge.Qdrant
      end

  The case installs the module on `"automation:memory"` for each test (so it is `async: false`),
  makes the memories of the test in it, keeps real notes there through Knowledge's own index job
  (`keep/2`), and searches them through the one door (`MishkaAutomation.Knowledge.search/3`).
  Every test below must pass for the built-in Postgres as for any other store:

    * a note is found by its words, with its citation, and its pieces fold into one hit;
    * two sites never mix: a site person finds nothing of another, a master only on the site it
      names;
    * two scopes never mix: a project's note is found by its project's runs and not by another
      project's; a personal note only by its owner's own searches, never by a run, not even the
      owner's (`Filter`, `personal`); a run reads out to the
      widest scope it is allowed, its own notes first;
    * an archived note is not found and its pieces are forgotten (`read/2` answers none); an
      item that is not fresh is never found while its pieces are still in the store;
    * the memories a caller picks narrow the search;
    * **the filter runs before the limit**: asked directly with a reader's filter and a limit of
      one, the store answers the one piece that reader may read, even when many better pieces it
      may not read are there; and every piece it answers passes the filter
      (`MishkaAutomation.Knowledge.System.Filter.match?/2`);
    * an edit replaces the item's pieces: `read/2` answers the new text alone.

  It does not test how a store ranks words (phrases, stop words, languages): a vector database
  ranks its own way, and the built-in words arm keeps its own tests.

  The store is the developer's: a service it calls must be running for the suite (a container,
  a local server), since the case proves the real store, not a stand-in. It needs the database:
  the case starts the sandbox and the site (`MishkaAutomation.Test.Case.automation_site/1`)
  itself.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions
  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.{Question, Reader}
  alias MishkaAutomation.Knowledge.System.Filter
  alias MishkaCmsCore.Test.Factory, as: CoreFactory

  @module {__MODULE__, :module}

  @refunds """
  # Refund policy

  Refunds take fourteen days from the day the desk hears of them.

  ## Who signs

  The desk signs a refund under one hundred; the owner signs the rest.
  """

  @draft %{
    "meta" => %{"name" => "Answers"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "all", "name" => "All"}],
    "steps" => [
      %{
        "id" => "one",
        "group" => "all",
        "type" => "condition",
        "name" => "One",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      }
    ]
  }

  using opts do
    module = Keyword.fetch!(opts, :module)

    quote do
      @system unquote(module)
      @moduletag :knowledge_system

      setup ctx, do: unquote(__MODULE__).installed(@system, ctx)

      for {name, check} <- unquote(__MODULE__).checks() do
        @check check
        test "#{inspect(@system)}: #{name}", ctx do
          apply(unquote(__MODULE__), @check, [@system, ctx])
        end
      end
    end
  end

  setup tags do
    MishkaAutomation.Test.Case.setup_sandbox(tags)
    :ok
  end

  setup {MishkaAutomation.Test.Case, :automation_site}

  @doc false
  def checks do
    [
      {"a note is found by its words with its citation, its pieces folded into one hit", :found},
      {"a site person finds nothing of another site, and a master only the site it names",
       :two_sites},
      {"a project's note is found by its project's runs, not by another project's", :projects},
      {"a run reads its scopes out to the widest, and its own notes come first", :ladder},
      {"a personal note is found only by its owner, never by a run", :personal},
      {"an archived note is not found and its pieces are forgotten", :archived},
      {"a piece of an item that is no longer fresh is never found", :not_fresh},
      {"the memories a caller picks narrow the search to them", :picked},
      {"the filter runs before the limit, and every piece answered passes it", :before_limit},
      {"an edit replaces the item's pieces", :edited}
    ]
  end

  @doc """
  Installs `module` on `"automation:memory"` for the test (the built-in one needs nothing) and
  adds a shared memory kept in it to the context as `memory`.
  """
  @spec installed(module(), map()) :: map()
  def installed(module, ctx) do
    key = module.info().key

    if key != "built_in" do
      :persistent_term.put(@module, module)
      :ok = MishkaCmsCore.Test.Installer.register!(__MODULE__.Hook, "automation:memory", %{})
      on_exit(fn -> :persistent_term.erase(@module) end)
    end

    %{memory: memory_in(module, ctx.site, ctx.admin), key: key}
  end

  defp memory_in(module, site, actor, opts \\ []),
    do: memory!(site, Keyword.merge([system: module.info().key, actor: actor], opts))

  defp run_reader(ctx, project, actor) do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    workflow =
      MishkaAutomation.Test.Factory.published_workflow!(
        %{project_id: project.id, draft: @draft},
        opts
      )

    run = MishkaAutomation.Test.Factory.start_run!(%{workflow_id: workflow.id}, opts)
    {:ok, reader} = Reader.for_run(run, "one", actor)
    {reader, Ash.load!(run, :workflow, authorize?: false, tenant: ctx.site.id)}
  end

  @doc false
  def found(_module, ctx) do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)

    result = ctx.admin |> search("refund fourteen days desk") |> assert_found(note, within: 1)
    assert [%{source: "note", scope: :site, passages: [_ | _]} = hit] = result.hits
    assert hit.note_id == note.id
    assert hit.title == "Refunds"
    assert %{note_id: note_id, version: 1, passage: passage} = hit.cite
    assert note_id == note.id
    assert passage =~ ~r/refund/i
    if ctx.key != "built_in", do: assert(ctx.key in result.arms)
  end

  @doc false
  def two_sites(module, ctx) do
    here = note!(ctx.memory, title: "Here", text: "Refunds take fourteen days.", actor: ctx.admin)
    other = CoreFactory.create_site!()

    stranger =
      CoreFactory.create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: other.id
      )

    there =
      note!(memory_in(module, other, stranger),
        title: "There",
        text: "Refunds take thirty days.",
        actor: stranger
      )

    index!(ctx.site)

    stranger |> search("refunds") |> assert_found(there) |> refute_found(here)
    ctx.admin |> search("refunds") |> assert_found(here) |> refute_found(there)

    master = CoreFactory.create_user_with_permissions!(["*"], site_id: nil)
    master |> search("refunds", site_id: ctx.site.id) |> assert_found(here) |> refute_found(there)
    master |> search("refunds", site_id: other.id) |> assert_found(there) |> refute_found(here)
  end

  @doc false
  def projects(_module, ctx) do
    project_note =
      note!(ctx.memory,
        title: "Plan",
        text: "Refunds take fourteen days.",
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )

    site_note =
      note!(ctx.memory, title: "Site", text: "Refunds are paid by hand.", actor: ctx.admin)

    index!(ctx.site)

    other =
      MishkaAutomation.Test.Factory.create_project!([name: "Other"],
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    {reader, _run} = run_reader(ctx, other, ctx.admin)
    reader |> search("refunds") |> refute_found(project_note) |> assert_found(site_note)

    {reader, _run} = run_reader(ctx, ctx.project, ctx.admin)
    reader |> search("refunds") |> assert_found(project_note)

    stranger = reader(ctx.site)
    stranger |> search("refunds") |> refute_found(project_note) |> assert_found(site_note)
  end

  @doc false
  def ladder(_module, ctx) do
    {reader, run} = run_reader(ctx, ctx.project, ctx.admin)

    workflow_note =
      note!(ctx.memory,
        title: "For this workflow",
        text: "Refunds take fourteen days.",
        scope: :workflow,
        workflow_id: run.workflow_id,
        actor: ctx.admin
      )

    site_note =
      note!(ctx.memory,
        title: "For the site",
        text: "Refunds take fourteen days.",
        actor: ctx.admin
      )

    index!(ctx.site)

    assert [first, _second] = search(reader, "refunds fourteen days").hits
    assert first.note_id == workflow_note.id

    reader
    |> search("refunds", widest: :project)
    |> assert_found(workflow_note)
    |> refute_found(site_note)
  end

  @doc false
  def personal(module, ctx) do
    owner =
      reader(ctx.site,
        permissions: [
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:automation:knowledge:memory"
        ]
      )

    notebook = memory_in(module, ctx.site, owner, kind: :personal)

    mine =
      note!(notebook,
        title: "Mine",
        text: "Refunds of my own shop take a week.",
        scope: :personal,
        actor: owner
      )

    index!(ctx.site)

    owner |> search("refunds") |> assert_found(mine)
    ctx.admin |> search("refunds") |> refute_found(mine)

    {reader, _run} = run_reader(ctx, ctx.project, owner)
    reader |> search("refunds") |> refute_found(mine)
    {reader, _run} = run_reader(ctx, ctx.project, ctx.admin)
    reader |> search("refunds") |> refute_found(mine)
  end

  @doc false
  def archived(module, ctx) do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    ctx.admin |> search("refund") |> assert_found(note)
    item = item(note)
    assert {:ok, [_ | _]} = module.read([item.id], %{site_id: ctx.site.id})

    note
    |> Ash.Changeset.for_destroy(:archive, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.destroy!()

    ctx.admin |> search("refund") |> refute_found(note)
    assert {:ok, []} = module.read([item.id], %{site_id: ctx.site.id})
  end

  @doc false
  def not_fresh(module, ctx) do
    note = note!(ctx.memory, title: "Refunds", text: @refunds, actor: ctx.admin)
    index!(ctx.site)
    ctx.admin |> search("refund") |> assert_found(note)

    for state <- [:gone, :stale, :failed, :skipped] do
      note |> item() |> Ash.Seed.update!(%{state: state})
      assert {:ok, [_ | _]} = module.read([item(note).id], %{site_id: ctx.site.id})
      ctx.admin |> search("refund") |> refute_found(note)
    end
  end

  @doc false
  def picked(module, ctx) do
    shelf = memory_in(module, ctx.site, ctx.admin, name: "Shelf")

    on_shelf =
      note!(shelf, title: "On the shelf", text: "Refunds take fourteen days.", actor: ctx.admin)

    elsewhere =
      note!(ctx.memory, title: "Elsewhere", text: "Refunds take fourteen days.", actor: ctx.admin)

    index!(ctx.site)

    ctx.admin
    |> search("refunds", memories: [shelf.id])
    |> assert_found(on_shelf)
    |> refute_found(elsewhere)
  end

  @doc false
  def before_limit(module, ctx) do
    owner =
      reader(ctx.site,
        permissions: [
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:automation:knowledge:memory"
        ]
      )

    notebook = memory_in(module, ctx.site, owner, kind: :personal)

    for n <- 1..12 do
      note!(notebook,
        title: "Refund #{n}",
        text: "Refund refunds fourteen days refund desk refund owner refund #{n}.",
        scope: :personal,
        actor: owner
      )
    end

    project_note =
      note!(ctx.memory,
        title: "Project refunds",
        text: "Refund refunds fourteen days refund desk refund owner.",
        scope: :project,
        project_id: ctx.project.id,
        actor: ctx.admin
      )

    site_note =
      note!(ctx.memory, title: "Site", text: "A refund is paid by hand.", actor: ctx.admin)

    index!(ctx.site)

    stranger = reader(ctx.site)
    {:ok, reader} = Reader.new(stranger)
    filter = Filter.new(reader, [ctx.memory.id, notebook.id])
    question = Question.new("refund refunds fourteen days desk owner")
    query = %{words: question.text, question: question, vector: nil, filter: filter, limit: 1}

    assert {:ok, [piece]} = module.search(query, %{site_id: ctx.site.id, reader: reader})
    assert piece.item_id == item(site_note).id

    {:ok, admin} = Reader.new(ctx.admin)
    wide = Filter.new(admin, [ctx.memory.id, notebook.id])

    assert {:ok, pieces} =
             module.search(%{query | filter: wide, limit: 50}, %{
               site_id: ctx.site.id,
               reader: admin
             })

    assert pieces != [] and Enum.all?(pieces, &Filter.match?(wide, &1))
    assert item(project_note).id in Enum.map(pieces, & &1.item_id)

    stranger
    |> search("refund refunds fourteen days desk owner", limit: 1)
    |> assert_found(site_note)
  end

  @doc false
  def edited(module, ctx) do
    note =
      note!(ctx.memory, title: "Refunds", text: "Refunds take fourteen days.", actor: ctx.admin)

    index!(ctx.site)

    note
    |> Ash.Changeset.for_update(
      :edit,
      %{text: "Refunds take thirty days.", opened_version: note.version_number},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    index!(ctx.site)
    assert {:ok, pieces} = module.read([item(note).id], %{site_id: ctx.site.id})
    text = Enum.map_join(pieces, " ", & &1.text)
    assert text =~ "thirty" and not (text =~ "fourteen")
    ctx.admin |> search("thirty") |> assert_found(note)
    ctx.admin |> search("fourteen") |> refute_found(note)
  end

  defmodule Hook do
    @moduledoc "Installs the system under test on `\"automation:memory\"` (`MishkaAutomation.Test.KnowledgeSystemCase`)."

    @doc false
    def call(%{modules: modules} = data) do
      case :persistent_term.get({MishkaAutomation.Test.KnowledgeSystemCase, :module}, nil) do
        nil -> {:reply, data}
        module -> {:reply, %{data | modules: modules ++ [module]}}
      end
    end
  end
end
