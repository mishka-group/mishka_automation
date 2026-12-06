# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TemplatesTest do
  # `register!/2` rebuilds the global "automation:templates" event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Core
  alias MishkaAutomation.Template.Page.Entry
  alias MishkaCmsCore.Test.Installer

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
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    draft = %{
      "meta" => %{"name" => "Call home"},
      "trigger" => %{"type" => "manual"},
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

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: project.id, draft: draft},
        actor: admin,
        tenant: site.id
      )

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
    params
    |> Map.merge(%{workflow_id: ctx.workflow.id})
    |> MishkaAutomation.save_template(actor: actor)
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

  test "a plugin's template is listed after the core's, with its source and group", ctx do
    :ok = Installer.register!(MishkaAutomation.Test.Hooks.Templates, "automation:templates")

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

  test "a template for every site is seen by every site and saved only by a master", ctx do
    assert {:error, error} = save(ctx, ctx.admin, %{name: "Everywhere", every_site: true})
    assert Exception.message(error) =~ "Only a master"

    assert {:ok, saved} = save(ctx, ctx.master, %{name: "Everywhere", every_site: true})
    assert is_nil(saved.site_id)

    seen =
      %{actor: ctx.stranger, site_id: ctx.other.id}
      |> Template.list()
      |> Enum.filter(& &1.saved?)

    assert [%{name: "Everywhere", every_site?: true}] = seen
  end

  test "a workflow the person may not read is not saved", ctx do
    assert {:error, _error} = save(ctx, ctx.stranger, %{name: "Not mine"})
  end

  test "the chips count each group, and a search keeps what holds every word", ctx do
    :ok = Installer.register!(MishkaAutomation.Test.Hooks.Templates, "automation:templates")
    {:ok, _saved} = save(ctx, ctx.admin, %{name: "Call home"})
    entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})

    [all | _] = groups = Template.groups(entries)
    assert all == %{value: "all", label: "All", count: length(entries)}
    assert List.last(groups) == %{value: "Saved here", label: "Saved here", count: 1}

    assert [%{key: "test_ext.ping"}] = Template.filter(entries, "all", "PING test")
    assert [] = Template.filter(entries, "Saved here", "ping")
    assert length(Template.filter(entries, "Testing", nil)) == 1
  end

  test "answers are built by the template's questions, with the page's sentences" do
    :ok = Installer.register!(MishkaAutomation.Test.Hooks.Templates, "automation:templates")
    {:ok, entry} = Template.fetch("test_ext.ping", %{})

    assert {:ok, %{approver: "role:editor", seconds: 1}} = Template.answers(entry, %{})
    assert {:ok, %{seconds: 5}} = Template.answers(entry, %{"seconds" => "5"})

    assert {:error, [%{field: :approver, message: message}]} =
             Template.answers(entry, %{"approver" => "anyone"})

    assert byte_size(message) > 0
    assert %{"approver" => "role:editor", "seconds" => 1} = Template.default_answers(entry)
  end

  test "a step type's template makes a draft with one step of it", ctx do
    assert {:ok, entry} = Template.fetch(Template.step_key("health_check"), %{actor: ctx.admin})
    assert [%{type: "health_check"}] = entry.steps

    assert %{"steps" => [%{"type" => "health_check", "id" => "health_check"}]} =
             Template.draft(entry, nil)

    assert :error = Template.fetch(Template.step_key("nope.missing"), %{actor: ctx.admin})
  end
end
