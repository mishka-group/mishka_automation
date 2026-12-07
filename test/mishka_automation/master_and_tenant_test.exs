# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MasterAndTenantTest do
  @moduledoc """
  What a person makes, changes, reads and removes in the admin has a master's actions and a
  site's, as Mishka Blog's records do: a master on All sites names the site (`:master_create`,
  `:master_update`, `:master_get`, `:master_destroy` and their kin), a site's admin works through
  the site's own actions on their own site only, is refused another site and the master's actions,
  and a reader is refused the writes. Each case runs with one site and with two, so nothing
  depends on how many sites there are.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Connection, Project, ProjectMember, Run, TemplateFeature, Workflow}
  alias MishkaAutomation.Project.PeopleForm
  alias MishkaAutomation.Template.Page.UseForm

  @all ["admin:dashboard:automation:*"]
  @reader ["admin:dashboard:automation:workflow"]

  setup %{sites: count} do
    site = create_site!()
    other = if count == 2, do: create_site!()
    admin = create_user_with_permissions!(@all, site_id: site.id)

    %{
      site: site,
      other: other,
      admin: admin,
      reader: create_user_with_permissions!(@reader, site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      project: create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    }
  end

  defp create(resource, action, input, opts),
    do: resource |> Ash.Changeset.for_create(action, input, opts) |> Ash.create()

  defp subscribe(topic) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    endpoint.subscribe(topic)
    topic
  end

  for count <- [1, 2] do
    describe "with #{count} site(s)" do
      @describetag sites: count

      test "Project: a master makes, reads, renames and deletes one on the site named", ctx do
        topic = subscribe("automation:project:#{ctx.site.id}:changed")

        assert {:ok, project} =
                 create(Project, :master_create, %{name: "Ops", site_id: ctx.site.id},
                   actor: ctx.master
                 )

        assert project.site_id == ctx.site.id
        id = project.id
        assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}}

        assert {:ok, read} = Ash.get(Project, id, action: :master_get, actor: ctx.master)

        assert {:ok, renamed} =
                 read
                 |> Ash.Changeset.for_update(:master_update, %{name: "Operations"},
                   actor: ctx.master
                 )
                 |> Ash.update()

        assert renamed.name == "Operations"
        {:ok, again} = Ash.get(Project, id, action: :master_get, actor: ctx.master)
        assert :ok = MishkaAutomation.master_destroy_project(again, actor: ctx.master)
        assert {:error, _gone} = Ash.get(Project, id, action: :master_get, actor: ctx.master)
      end

      test "Project: a site admin makes one only on their own site; a reader none", ctx do
        assert {:ok, %{site_id: site_id}} =
                 MishkaAutomation.create_project(%{name: "Mine"},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )

        assert site_id == ctx.site.id

        assert {:error, _master_only} =
                 create(Project, :master_create, %{name: "Ops", site_id: ctx.site.id},
                   actor: ctx.admin
                 )

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.create_project(%{name: "Read"},
                   actor: ctx.reader,
                   tenant: ctx.site.id
                 )

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.create_project(%{name: "There"},
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end
      end

      test "People: a master gives, changes and takes a role in a project of any site", ctx do
        person = create_user_with_permissions!(@reader, site_id: ctx.site.id)

        assert {:ok, %{added: 1}} =
                 create(
                   PeopleForm,
                   :master_add,
                   %{
                     site_id: ctx.site.id,
                     project_id: ctx.project.id,
                     user_ids: [person.id],
                     role: :viewer
                   },
                   actor: ctx.master
                 )

        member =
          ProjectMember
          |> Ash.Query.filter(user_id == ^person.id)
          |> Ash.Query.load(:user_text)
          |> Ash.read_one!(action: :master_read, actor: ctx.master)

        assert member.site_id == ctx.site.id

        assert {:ok, %{role: :editor} = changed} =
                 member
                 |> Ash.Changeset.for_update(:master_change_role, %{role: :editor},
                   actor: ctx.master
                 )
                 |> Ash.update()

        {:ok, listed} = Ash.get(ProjectMember, changed.id, action: :master_get, actor: ctx.master)
        assert :ok = MishkaAutomation.master_remove_member(listed, actor: ctx.master)

        assert {:error, _master_only} =
                 create(
                   PeopleForm,
                   :master_add,
                   %{
                     site_id: ctx.site.id,
                     project_id: ctx.project.id,
                     user_ids: [person.id],
                     role: :viewer
                   },
                   actor: ctx.admin
                 )

        assert {:ok, %{added: 1}} =
                 create(
                   PeopleForm,
                   :add,
                   %{project_id: ctx.project.id, user_ids: [person.id], role: :runner},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )
      end

      test "Workflow: a master makes one on the site named, by hand or from a template", ctx do
        topic = subscribe("automation:workflow:#{ctx.site.id}:created")

        assert {:ok, workflow} =
                 create(
                   Workflow,
                   :master_create,
                   %{name: "Picked", project_id: ctx.project.id, site_id: ctx.site.id},
                   actor: ctx.master
                 )

        assert workflow.site_id == ctx.site.id
        id = workflow.id
        assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}}

        assert {:ok, made} =
                 MishkaAutomation.master_create_from_template(
                   "check_addresses",
                   %{site_id: ctx.site.id, name: "From a template"},
                   actor: ctx.master
                 )

        assert made.site_id == ctx.site.id
        assert made.template_key == "check_addresses"

        assert {:error, _master_only} =
                 MishkaAutomation.master_create_from_template(
                   "check_addresses",
                   %{site_id: ctx.site.id},
                   actor: ctx.admin
                 )
      end

      test "Use a template: the master's form names the site, the site admin's is their own",
           ctx do
        assert {:error, error} =
                 create(UseForm, :master_use, %{template: "check_addresses", name: "No site"},
                   actor: ctx.master
                 )

        assert Exception.message(error) =~ "Pick the site to make it on."

        assert {:ok, %{workflow_id: master_made}} =
                 create(
                   UseForm,
                   :master_use,
                   %{template: "check_addresses", name: "Master's", site_id: ctx.site.id},
                   actor: ctx.master
                 )

        assert {:ok, %{workflow_id: admin_made}} =
                 create(UseForm, :use, %{template: "check_addresses", name: "Admin's"},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )

        made = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
        assert Enum.sort([master_made, admin_made]) == made |> Enum.map(& &1.id) |> Enum.sort()

        assert {:error, _refused} =
                 create(UseForm, :use, %{template: "check_addresses", name: "Read"},
                   actor: ctx.reader,
                   tenant: ctx.site.id
                 )

        assert length(MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)) ==
                 2

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   create(UseForm, :use, %{template: "check_addresses", name: "There"},
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end
      end

      test "Featured: a master features on the site named, a site admin on their own", ctx do
        topic = subscribe("automation:template:#{ctx.site.id}:changed")

        assert {:ok, row} =
                 MishkaAutomation.master_feature_template("check_addresses", ctx.site.id,
                   actor: ctx.master
                 )

        assert row.site_id == ctx.site.id
        id = row.id
        assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}}

        assert {:ok, %{featured: false}} =
                 MishkaAutomation.master_unfeature_template("check_addresses", ctx.site.id,
                   actor: ctx.master
                 )

        assert {:ok, %{featured: true}} =
                 MishkaAutomation.feature_template("check_addresses",
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )

        assert {:error, _master_only} =
                 MishkaAutomation.master_feature_template("check_addresses", ctx.site.id,
                   actor: ctx.admin
                 )

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.feature_template("check_addresses",
                   actor: ctx.reader,
                   tenant: ctx.site.id
                 )

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.feature_template("check_addresses",
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )

          assert [] = TemplateFeature |> Ash.read!(tenant: ctx.other.id, authorize?: false)
        end
      end

      test "Connection: a master makes, reads, changes and removes one on any site", ctx do
        topic = subscribe("automation:connection:#{ctx.site.id}:created")

        assert {:ok, connection} =
                 create(
                   Connection,
                   :master_create,
                   %{
                     name: "Warehouse",
                     kind: "bearer",
                     base_url: "https://warehouse.example",
                     secret: "a-long-enough-secret",
                     site_id: ctx.site.id
                   },
                   actor: ctx.master
                 )

        assert connection.site_id == ctx.site.id
        id = connection.id
        assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}}

        assert [%{id: ^id} = listed] =
                 Ash.read!(Connection, action: :master_read, actor: ctx.master)

        assert {:ok, changed} =
                 listed
                 |> Ash.Changeset.for_update(:master_update, %{description: "Stock"},
                   actor: ctx.master
                 )
                 |> Ash.update()

        assert changed.description == "Stock"
        {:ok, opened} = Ash.get(Connection, id, action: :master_get, actor: ctx.master)

        assert :ok =
                 opened
                 |> Ash.Changeset.for_destroy(:master_destroy, %{}, actor: ctx.master)
                 |> Ash.destroy()

        assert [] = Ash.read!(Connection, action: :master_read, actor: ctx.master)

        assert {:error, _master_only} =
                 Ash.read(Connection, action: :master_read, actor: ctx.admin)

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.create_connection(
                     %{
                       name: "There",
                       kind: "bearer",
                       base_url: "https://there.example",
                       secret: "a-long-enough-secret"
                     },
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end
      end

      test "Run now: a master starts a run on the workflow's site, a site admin on their own",
           ctx do
        %{workflow: workflow} =
          live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin)

        topic = subscribe("automation:run:#{ctx.site.id}:created")

        assert {:ok, run} =
                 create(
                   Run,
                   :master_start,
                   %{workflow_id: workflow.id, sandbox: true, site_id: ctx.site.id},
                   actor: ctx.master
                 )

        assert run.site_id == ctx.site.id
        id = run.id
        assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}}

        assert {:error, _master_only} =
                 create(
                   Run,
                   :master_start,
                   %{workflow_id: workflow.id, sandbox: true, site_id: ctx.site.id},
                   actor: ctx.admin
                 )

        assert {:ok, _run} =
                 MishkaAutomation.start_run(%{workflow_id: workflow.id, sandbox: true},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.start_run(%{workflow_id: workflow.id, sandbox: true},
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end
      end
    end
  end
end
