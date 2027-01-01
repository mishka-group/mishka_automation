# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TemplatesTest do
  # `register!/2` rebuilds the global "automation:templates" event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{Events, Plugins, SavedTemplate, Scope}
  alias MishkaAutomation.Hooks.SavedTemplates
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Core
  alias MishkaAutomation.Template.Page.Entry

  @area "admin:dashboard:automation:workflow"

  defmodule PingContract do
    use MishkaAutomation.Test.PluginCase,
      kind: :templates,
      module: MishkaAutomation.Test.Templates.Ping
  end

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    draft = %{
      "meta" => %{"name" => "Call home"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "call",
          "group" => "main",
          "type" => "http",
          "name" => "Call",
          "settings" => %{
            "url" => "/ping",
            "connection" => "Home API",
            "headers" => %{"Authorization" => "Bearer abc", "Accept" => "text/plain"}
          }
        }
      ]
    }

    # A draft from before a typed key was refused still holds one.
    workflow =
      %{project_id: project.id, name: "Call home"}
      |> create_workflow!(actor: admin, tenant: site.id)
      |> Ash.Seed.update!(%{draft: draft})

    %{
      site: site,
      other: other,
      admin: admin,
      workflow: workflow,
      stranger: create_user_with_permissions!([@area], site_id: other.id),
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  defp save(ctx, actor, params) do
    params = Map.merge(params, %{workflow_id: ctx.workflow.id})
    Scope.create(SavedTemplate, :save_from_workflow, params, actor, ctx.workflow.site_id)
  end

  test "a need is a connection with its kind or an extension with its app, checked as it compiles" do
    need_of = fn need ->
      Code.compile_string("""
      defmodule MishkaAutomation.TemplatesTest.Needy do
        use MishkaAutomation.Template,
          key: "test.needy", label: "Needy", summary: "Needs one thing.", group: "Test",
          source: "Test", icon: "send", tint: :blue, needs: [#{need}]
        def draft(_answers), do: %{}
      end
      """)
    end

    assert_raise CompileError, ~r/does not fit MishkaAutomation.Template/, fn ->
      need_of.(~s|%{kind: :connection, name: "Mail", help: "To send"}|)
    end

    assert_raise CompileError, ~r/does not fit MishkaAutomation.Template/, fn ->
      need_of.(~s|%{kind: :extension, name: "Blog", help: "For posts"}|)
    end

    [{module, _binary}] =
      need_of.(~s|%{kind: :extension, name: "Blog", help: "For posts", app: :mishka_blog}|)

    assert [%{kind: :extension, app: :mishka_blog}] = module.info().needs
  end

  test "a usual cost is a short text a template may declare, and a blank one is refused" do
    cost_of = fn cost ->
      Code.compile_string("""
      defmodule MishkaAutomation.TemplatesTest.Costly do
        use MishkaAutomation.Template,
          key: "test.costly", label: "Costly", summary: "Costs something.", group: "Test",
          source: "Test", icon: "send", tint: :blue#{cost}
        def draft(_answers), do: %{}
      end
      """)
    end

    assert_raise CompileError, ~r/does not fit MishkaAutomation.Template/, fn ->
      cost_of.(~s|, usual_cost: ""|)
    end

    [{costly, _binary}] = cost_of.(~s|, usual_cost: "About $0.02 a run"|)
    assert costly.info().usual_cost == "About $0.02 a run"

    [{free, _binary}] = cost_of.("")
    assert is_nil(free.info().usual_cost)
  end

  test "an entry carries the usual cost its template declares, and a saved template has none",
       ctx do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)
    {:ok, saved} = save(ctx, ctx.admin, %{name: "Call home"})

    entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})
    costs = Map.new(entries, &{&1.key, &1.usual_cost})

    assert costs["test_ext.ping"] == "About $0.02 a run"
    assert costs["watch_site"] == nil
    assert costs["saved." <> saved.id] == nil
  end

  test "a plugin's template is listed after the core's, with its source and group", ctx do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)

    entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})
    keys = Enum.map(entries, & &1.key)

    assert List.last(keys) == "test_ext.ping"

    assert Enum.take(keys, length(Core.templates())) ==
             Enum.map(Core.templates(), &Plugins.key(&1))

    ping = Enum.find(entries, &(&1.key == "test_ext.ping"))
    assert %Entry{source: "Test extension", group: "Testing", trigger: "manual"} = ping
    assert [%{name: "Ask", kind: :human}, %{name: "Wait a moment"}] = ping.steps
    assert ping.mix == [:trigger, :human, :other]
    assert ping.shape =~ "by hand"

    assert %{value: "Testing", count: 1} =
             Enum.find(Template.groups(entries), &(&1.value == "Testing"))

    assert {:ok, ^ping} = Template.fetch("test_ext.ping", %{actor: ctx.admin})
  end

  test "a site's saved template keeps no secret and is seen only on its site", ctx do
    assert {:ok, saved} = save(ctx, ctx.admin, %{name: "Call home", asks: ["approver"]})

    assert saved.site_id == ctx.site.id
    headers = hd(saved.draft["steps"])["settings"]["headers"]
    assert headers == %{"Accept" => "text/plain"}

    [entry] =
      %{actor: ctx.admin, site_id: ctx.site.id}
      |> Template.list()
      |> Enum.filter(& &1.saved?)

    assert entry.group == Template.saved_group()
    assert entry.source == "Saved by you"
    assert [%{kind: :connection, name: "Home API"}] = entry.needs
    assert entry.questions == MishkaAutomation.Template.Questions.Saved

    assert [] ==
             %{actor: ctx.stranger, site_id: ctx.other.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?)

    assert :error =
             Template.fetch("saved." <> saved.id, %{actor: ctx.stranger, site_id: ctx.other.id})
  end

  test "a master saves one on the workflow's site, seen there and by a master on All sites only",
       ctx do
    assert {:ok, saved} = save(ctx, ctx.master, %{name: "By a master"})
    assert saved.site_id == ctx.site.id

    assert [] ==
             %{actor: ctx.stranger, site_id: ctx.other.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?)

    for site_id <- [ctx.site.id, nil] do
      assert [%{name: "By a master"}] =
               %{actor: ctx.master, site_id: site_id}
               |> Template.list()
               |> Enum.filter(& &1.saved?)
    end

    assert [] ==
             %{actor: ctx.master, site_id: ctx.other.id}
             |> Template.list()
             |> Enum.filter(& &1.saved?)
  end

  test "a workflow the person may not read is not saved", ctx do
    assert {:error, _error} = save(ctx, ctx.stranger, %{name: "Not mine"})
  end

  test "a viewer of the workflow's project may not save it as a template; an editor may", ctx do
    [viewer, editor] =
      for role <- [:viewer, :editor] do
        person = create_user_with_permissions!([@area], site_id: ctx.site.id)

        MishkaAutomation.add_member!(
          %{project_id: ctx.workflow.project_id, user_id: person.id, role: role},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

        person
      end

    assert {:error, %Ash.Error.Forbidden{}} = save(ctx, viewer, %{name: "Viewer's"})
    assert {:ok, %{site_id: site_id}} = save(ctx, editor, %{name: "Editor's"})
    assert site_id == ctx.site.id
  end

  test "another site's admin may not remove it; its site's admin and a master may", ctx do
    {:ok, mine} = save(ctx, ctx.admin, %{name: "This site's"})
    {:ok, masters} = save(ctx, ctx.master, %{name: "A master's"})

    other_admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.other.id)

    assert {:error, %Ash.Error.Forbidden{}} = Scope.destroy(mine, :destroy, other_admin)

    assert :ok = Scope.destroy(mine, :destroy, ctx.admin)
    assert :ok = Scope.destroy(masters, :destroy, ctx.master)
  end

  test "the chips count each group, and a search keeps what holds every word", ctx do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)
    {:ok, _saved} = save(ctx, ctx.admin, %{name: "Call home"})
    entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})

    [all | _] = groups = Template.groups(entries)
    assert all == %{value: "all", label: "All", count: length(entries)}
    assert List.last(groups) == %{value: "Saved here", label: "Saved here", count: 1}

    assert [%{key: "test_ext.ping"}] = Template.filter(entries, "all", "PING test")
    assert [] = Template.filter(entries, "Saved here", "ping")
    assert length(Template.filter(entries, "Testing", nil)) == 1
  end

  test "the groups stand in the design's order, any other after them" do
    entries =
      for group <- ["Zoo", "Operations", "Content", "Marketing"],
          do: %Entry{key: group, name: group, origin: :plugin, group: group}

    assert ["All", "Content", "Marketing", "Operations", "Zoo"] ==
             Enum.map(Template.groups(entries), & &1.label)
  end

  test "answers are built by the template's questions, with the page's sentences" do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)
    {:ok, entry} = Template.fetch("test_ext.ping", %{})

    assert {:ok, %{approver: "role:editor", seconds: 1}} = Template.answers(entry, %{})
    assert {:ok, %{seconds: 5}} = Template.answers(entry, %{"seconds" => "5"})

    assert {:error, [%{field: :approver, message: message}]} =
             Template.answers(entry, %{"approver" => "anyone"})

    assert unmarked(message) == "This is not written the way it should be."
    assert %{"approver" => "role:editor", "seconds" => 1} = Template.default_answers(entry)
  end

  test "a repository that is not written as GitHub names it is told how it is, by each of its templates" do
    asking =
      for module <- Plugins.all(:templates),
          Plugins.values(module).settings,
          "repo" in fields(module),
          do: Entry.of_module(module)

    keys = Enum.map(asking, & &1.key)
    assert "check_issues" in keys and "review_pull" in keys

    for entry <- asking,
        wrong <- ["repository", "https://github.com/octo-org/site", "octo org/site", "-octo/site"] do
      assert [%{field: :repo, message: said}] =
               refused(Template.answers(entry, %{"repo" => wrong}))

      assert said == "A repository is written as owner/name."
    end

    for entry <- asking do
      assert {:ok, %{repo: "octo-org/site"}} =
               Template.answers(entry, %{"repo" => " octo-org/site "})
    end
  end

  test "a refused answer of any template is a plain sentence that never holds a name in code" do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)
    modules = for module <- Plugins.all(:templates), Plugins.values(module).settings, do: module
    assert length(modules) > 6
    wrong = ["", "-5", "0", "0.5", "1.5", "not one", "999999999", String.duplicate("a", 100_001)]

    for module <- modules, field <- fields(module), answer <- wrong do
      entry = Entry.of_module(module)

      for %{message: message} <- refused(Template.answers(entry, %{field => answer})) do
        said = unmarked(message)
        assert said =~ ~r/^[A-Z].*\.$/, "#{inspect(module)} #{field}: #{said}"
        refute said =~ "_" or said =~ "field", "#{inspect(module)} #{field}: #{said}"
      end
    end
  end

  defp fields(module) do
    for %{name: name, kind: :field} <-
          GuardedStruct.Info.describe(Plugins.values(module).settings).fields,
        do: Atom.to_string(name)
  end

  defp refused({:error, refused}), do: refused
  defp refused({:ok, _built}), do: []

  test "saved templates are an Automation installer plugin on the templates event" do
    assert SavedTemplates in MishkaAutomation.Application.plugins()
    assert SavedTemplates.config(:__event__) == Events.templates()
    assert Plugins.event(:templates) == Events.templates()
  end

  test "a saved template is listed and found only while its installer plugin runs", ctx do
    {:ok, saved} = save(ctx, ctx.admin, %{name: "Call home"})
    context = %{actor: ctx.admin, site_id: ctx.site.id}
    key = "saved." <> saved.id

    ref = watch_telemetry([Template.listed_event()])
    {listed, reads} = queries(fn -> Template.list(context) end)
    assert [%{key: ^key, saved?: true}] = Enum.filter(listed, & &1.saved?)
    assert Enum.count(reads, &(&1 == "mishka_automation_saved_templates")) == 1
    assert_received {[:mishka_cms, :automation_templates, :listed], ^ref, %{saved: 1}, _meta}
    assert {:ok, %{key: ^key}} = Template.fetch(key, context)

    {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, SavedTemplates, false)
    on_exit(fn -> MishkaInstaller.Event.Event.enable(SavedTemplates, false) end)

    assert [] = context |> Template.list() |> Enum.filter(& &1.saved?)
    assert :error = Template.fetch(key, context)
    assert {:ok, %{key: "watch_site"}} = Template.fetch("watch_site", context)
  end

  test "another site's saved template never arrives through the event", ctx do
    {:ok, saved} = save(ctx, ctx.admin, %{name: "Call home"})
    theirs = %{actor: ctx.stranger, site_id: ctx.other.id}

    reply =
      MishkaInstaller.Event.Hook.call(Events.templates(), %{
        modules: [],
        entries: [],
        context: theirs
      })

    assert reply.entries == []
    assert :error = Template.fetch("saved." <> saved.id, theirs)

    assert :error =
             Template.fetch("saved." <> saved.id, %{actor: ctx.stranger, site_id: ctx.site.id})
  end

  test "a plugin adds a data template beside the modules, and a workflow is made from it", ctx do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.TemplateEntries)
    context = %{actor: ctx.admin, site_id: ctx.site.id}

    entries = Template.list(context)
    assert %{name: "From the marketplace", group: "Marketplace"} = List.last(entries)
    assert {:ok, entry} = Template.fetch("test_ext.market", context)
    assert [%{name: "Call"}] = entry.steps

    assert {:ok, workflow} =
             MishkaAutomation.create_from_template("test_ext.market", %{},
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert workflow.name == "From the marketplace"
    assert [%{"type" => "http"}] = workflow.draft["steps"]
  end

  test "a step type's template makes a draft with one step of it", ctx do
    assert {:ok, entry} = Template.fetch(Template.step_key("health_check"), %{actor: ctx.admin})
    assert [%{type: "health_check"}] = entry.steps

    assert %{"steps" => [%{"type" => "health_check", "id" => "health_check"}]} =
             Template.draft(entry, nil)

    assert :error = Template.fetch(Template.step_key("nope.missing"), %{actor: ctx.admin})
  end
end
