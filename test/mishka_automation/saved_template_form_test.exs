# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SavedTemplateFormTest do
  @moduledoc """
  The save form as designed (#56, #112): who may use a saved template (the people of its project,
  everyone on its site, every site of this install for a master only), what its setup asks
  (a connection, who answers its cards) and where each answer lands in the workflow made from it,
  and the icon, tint and group its card shows.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{Plugins, SavedTemplate, Scope, Template}

  @area "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Call and ask"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "call",
        "group" => "main",
        "type" => "http",
        "name" => "Call",
        "settings" => %{"url" => "/ping", "connection" => "Home API"}
      },
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)
    elsewhere = create_project!(%{name: "Shop"}, opts)
    workflow = create_workflow!(%{project_id: project.id, draft: @draft}, opts)

    %{
      site: site,
      other: other,
      admin: admin,
      workflow: workflow,
      member: member!(site, project, admin, :viewer),
      outsider: member!(site, elsewhere, admin, :editor),
      stranger: create_user_with_permissions!([@area], site_id: other.id),
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  defp member!(site, project, admin, role) do
    person = create_user_with_permissions!([@area], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: person.id, role: role},
      actor: admin,
      tenant: site.id
    )

    person
  end

  defp save(ctx, actor, params) do
    params = Map.merge(params, %{workflow_id: ctx.workflow.id})
    Scope.create(SavedTemplate, :save_from_workflow, params, actor, ctx.workflow.site_id)
  end

  defp saved(actor, site_id) do
    %{actor: actor, site_id: site_id}
    |> Template.list()
    |> Enum.filter(& &1.saved?)
    |> Enum.map(& &1.name)
  end

  defp make(ctx, saved, answers, actor \\ nil) do
    MishkaAutomation.create_from_template("saved." <> saved.id, %{answers: answers},
      actor: actor || ctx.admin,
      tenant: ctx.site.id
    )
  end

  describe "who may use it" do
    test "the project's people by default: a member uses it, a person of another project never",
         ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "Project only"})

      assert template.project_id == ctx.workflow.project_id
      assert template.site_id == ctx.site.id

      assert saved(ctx.member, ctx.site.id) == ["Project only"]
      assert saved(ctx.admin, ctx.site.id) == ["Project only"]
      assert saved(ctx.outsider, ctx.site.id) == []
      assert saved(ctx.stranger, ctx.other.id) == []

      key = "saved." <> template.id
      assert {:ok, _entry} = Template.fetch(key, %{actor: ctx.member, site_id: ctx.site.id})
      assert :error = Template.fetch(key, %{actor: ctx.outsider, site_id: ctx.site.id})

      assert {:ok, []} =
               MishkaAutomation.usable_templates(%{}, actor: ctx.outsider, tenant: ctx.site.id)

      assert {:error, _refused} = make(ctx, template, %{}, ctx.outsider)
    end

    test "everyone on this site: every person of the site, never another site", ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "This site", who: :site})

      assert is_nil(template.project_id)
      assert template.site_id == ctx.site.id
      assert saved(ctx.outsider, ctx.site.id) == ["This site"]
      assert saved(ctx.member, ctx.site.id) == ["This site"]
      assert saved(ctx.stranger, ctx.other.id) == []
    end

    test "every site of this install is no choice: a template is of one site, a master's too",
         ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               save(ctx, ctx.master, %{name: "Everywhere", who: :every_site})

      {:ok, template} = save(ctx, ctx.master, %{name: "A master's", who: :site})

      assert template.site_id == ctx.site.id
      assert saved(ctx.outsider, ctx.site.id) == ["A master's"]
      assert saved(ctx.stranger, ctx.other.id) == []
    end
  end

  describe "what its setup asks" do
    test "who answers its cards lands on every step that asks a person", ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "Ask", asks: ["approver"]})

      {:ok, workflow} = make(ctx, template, %{"approver" => "role:editor"})

      [call, ask] = workflow.draft["steps"]
      assert ask["settings"]["answered_by"] == ["role:editor"]
      assert call["settings"]["connection"] == "Home API"
    end

    test "a connection lands on every step that signs in", ctx do
      MishkaAutomation.create_connection!(
        %{
          name: "Shop API",
          kind: "bearer",
          base_url: "https://shop.example.com",
          secret: "a-long-enough-secret"
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      {:ok, template} = save(ctx, ctx.admin, %{name: "Connect", asks: ["connection"]})

      {:ok, entry} =
        Template.fetch("saved." <> template.id, %{actor: ctx.admin, site_id: ctx.site.id})

      assert entry.asks == [:connection]

      {:ok, workflow} = make(ctx, template, %{"connection" => "Shop API"})

      [call, ask] = workflow.draft["steps"]
      assert call["settings"]["connection"] == "Shop API"
      assert ask["settings"]["answered_by"] == ["role:publisher"]
    end

    test "what it needs follows the connection answered, and the saved one when none is", ctx do
      MishkaAutomation.create_connection!(
        %{
          name: "Shop API",
          kind: "bearer",
          base_url: "https://shop.example.com",
          secret: "a-long-enough-secret"
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      {:ok, template} = save(ctx, ctx.admin, %{name: "Needs", asks: ["connection"]})

      {:ok, entry} =
        Template.fetch("saved." <> template.id, %{actor: ctx.admin, site_id: ctx.site.id})

      named = fn answers ->
        entry
        |> Template.needs(ctx.site.id, ctx.admin, answers)
        |> Enum.map(&{&1.name, &1.connected?})
      end

      assert named.(nil) == [{"Home API", false}]
      assert named.(%{}) == [{"Home API", false}]
      assert named.(%{"connection" => ""}) == [{"Home API", false}]
      assert named.(%{"connection" => "Shop API"}) == [{"Shop API", true}]
      assert named.(%{connection: "Other API"}) == [{"Other API", false}]
    end

    test "a template that does not ask for a connection needs what it was saved with", ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "Plain needs", asks: ["approver"]})

      {:ok, entry} =
        Template.fetch("saved." <> template.id, %{actor: ctx.admin, site_id: ctx.site.id})

      assert [%{name: "Home API"}] =
               Template.needs(entry, ctx.site.id, ctx.admin, %{"connection" => "Shop API"})
    end

    test "an empty connection keeps the one it was saved with", ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "Keep", asks: ["connection", "approver"]})

      {:ok, workflow} = make(ctx, template, %{"connection" => "", "approver" => "role:editor"})

      [call, ask] = workflow.draft["steps"]
      assert call["settings"]["connection"] == "Home API"
      assert ask["settings"]["answered_by"] == ["role:editor"]
    end

    test "a question it does not ask changes nothing, whatever is posted", ctx do
      {:ok, template} = save(ctx, ctx.admin, %{name: "Asks nothing", asks: []})

      {:ok, entry} =
        Template.fetch("saved." <> template.id, %{actor: ctx.admin, site_id: ctx.site.id})

      assert entry.questions == nil

      {:ok, workflow} = make(ctx, template, %{"approver" => "role:editor", "connection" => "X"})

      assert workflow.draft["steps"] == @draft["steps"]
    end

    test "an ask other than these is refused", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               save(ctx, ctx.admin, %{name: "Budget", asks: ["budget"]})
    end
  end

  describe "its card" do
    test "an icon, a tint and a group, Saved here by default", ctx do
      {:ok, plain} = save(ctx, ctx.admin, %{name: "Plain"})

      {:ok, chosen} =
        save(ctx, ctx.admin, %{name: "Chosen", icon: "bell", tint: :green, group: "Monitoring"})

      entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})
      plain_entry = Enum.find(entries, &(&1.key == "saved." <> plain.id))
      chosen_entry = Enum.find(entries, &(&1.key == "saved." <> chosen.id))

      assert %{icon: "grid", tint: :peach, group: "Saved here"} = plain_entry
      assert %{icon: "bell", tint: :green, group: "Monitoring", saved?: true} = chosen_entry

      assert %{count: 1} = Enum.find(Template.groups(entries), &(&1.value == "Saved here"))
    end

    test "the group is kept as the template module wrote it and translated where it is shown",
         ctx do
      raw = for module <- Plugins.all(:templates), do: Plugins.values(module).group
      choices = SavedTemplate.group_choices()

      assert {Template.saved_group(), ""} == hd(choices)
      assert Enum.sort(Enum.map(tl(choices), &elem(&1, 1))) == raw |> Enum.uniq() |> Enum.sort()

      {:ok, saved} = save(ctx, ctx.admin, %{name: "Grouped", group: "Monitoring"})
      assert saved.group == "Monitoring"

      entries = Template.list(%{actor: ctx.admin, site_id: ctx.site.id})
      entry = Enum.find(entries, &(&1.key == "saved." <> saved.id))
      assert entry.group == Gettext.dgettext(MishkaCmsCore.Gettext, "default", "Monitoring")

      modules = Enum.count(raw, &(&1 == "Monitoring"))

      assert %{count: count} = Enum.find(Template.groups(entries), &(&1.value == entry.group))

      assert count == modules + 1,
             "it counts in the chip of the template modules that share the group"
    end

    test "an icon or a tint it does not know is refused", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               save(ctx, ctx.admin, %{name: "Odd", icon: "not-an-icon"})

      assert {:error, %Ash.Error.Invalid{}} = save(ctx, ctx.admin, %{name: "Odd", tint: :red})
    end
  end
end
