# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MasterAndTenantRowsTest do
  @moduledoc """
  What a person does to a row has a master's action and a site's, as Mishka Blog's
  `{:master_publish, :publish}`: a workflow's pause, publish, move, lower level and the rest, a
  trigger's add, edit and remove, a template try's keep and drop, a decision's answer, give and
  take back, a run's stop, a saved template and a named draft. A master runs `:master_<action>`
  with no tenant on the row's site (`MishkaAutomation.Scope`), a site's admin the site's action on
  their own site only, refused the master's and another site's, and a reader is refused. Each
  change is broadcast. Each case runs with one site and with two.
  """
  # The engine runs: its Jido processes share the sandbox.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Run, SavedTemplate, Scope, Trigger, Workflow, WorkflowDraft}

  @all ["admin:dashboard:automation:*"]
  @reader ["admin:dashboard:automation:workflow"]

  @ask %{
    "meta" => %{"name" => "Answers"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ]
  }

  setup %{sites: count} do
    site = create_site!()
    other = if count == 2, do: create_site!()
    admin = create_user_with_permissions!(@all, site_id: site.id)

    %{workflow: workflow, project: project} =
      live_workflow(%{"type" => "manual"}, site: site, admin: admin)

    %{
      site: site,
      other: other,
      admin: admin,
      opts: [actor: admin, tenant: site.id],
      reader: create_user_with_permissions!(@reader, site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      project: project,
      workflow: workflow
    }
  end

  defp subscribe(topic) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    endpoint.subscribe(topic)
    topic
  end

  defp heard(topic, id),
    do: assert_receive(%Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: %{id: ^id}}})

  defp waiting_card(ctx) do
    workflow =
      published_workflow!(%{project_id: ctx.project.id, draft: @ask, name: "Answers"}, ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    {:ok, cards} = MishkaAutomation.deck_waiting(ctx.opts)
    {Enum.find(cards, &(&1.run_id == run.id)), run}
  end

  for count <- [1, 2] do
    describe "with #{count} site(s)" do
      @describetag sites: count

      test "Workflow: a master pauses, turns on, lowers, renames, moves, publishes, archives, brings back, copies and deletes one",
           ctx do
        %{master: master, workflow: workflow} = ctx
        topic = subscribe("automation:workflow:#{workflow.id}")

        assert {:ok, paused} = Scope.update(workflow, :pause, %{reason: "Redesign"}, master)
        assert paused.state == :paused and paused.paused_by_id == master.id
        heard(topic, workflow.id)

        assert {:ok, %{state: :active} = on} = Scope.update(paused, :resume, master)

        assert {:ok, %{level: 1} = lowered} =
                 Scope.update(on, :lower_level, %{level: 1, reason: "Asks first"}, master)

        assert {:ok, %{name: "Renamed"} = renamed} =
                 Scope.update(lowered, :update_settings, %{name: "Renamed"}, master)

        second = create_project!(%{name: "Second"}, ctx.opts)
        assert {:ok, moved} = Scope.update(renamed, :move, %{project_id: second.id}, master)
        assert moved.project_id == second.id

        assert {:ok, published} = Scope.update(moved, :publish, %{note: "Again"}, master)
        assert published.live_version_id != workflow.live_version_id

        assert {:ok, %{site_id: site_id}} =
                 Scope.create(
                   Workflow,
                   :duplicate,
                   %{workflow_id: workflow.id},
                   master,
                   ctx.site.id
                 )

        assert site_id == ctx.site.id

        assert {:ok, %{state: :archived} = archived} =
                 Scope.update(published, :archive, %{reason: "Old"}, master)

        assert {:ok, back} = Scope.update(archived, :unarchive, master)
        assert back.state == :paused
        assert :ok = Scope.destroy(back, :destroy, master)
        assert {:error, _gone} = Ash.get(Workflow, workflow.id, action: :read_any, actor: master)
      end

      test "Workflow: a site admin on their own site only; the master's action and a reader refused",
           ctx do
        %{admin: admin, workflow: workflow} = ctx

        assert {:error, _master_only} =
                 workflow
                 |> Ash.Changeset.for_update(:master_pause, %{}, actor: admin)
                 |> Ash.update()

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.pause_workflow(workflow, %{},
                   actor: ctx.reader,
                   tenant: ctx.site.id
                 )

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.pause_workflow(workflow, %{},
                     actor: admin,
                     tenant: ctx.other.id
                   )
        end

        assert {:ok, %{state: :paused}} = Scope.update(workflow, :pause, %{}, admin)
        assert {:ok, %{state: :paused}} = Ash.get(Workflow, workflow.id, ctx.opts)
      end

      test "Template try: a master keeps one and drops another on its site; a site admin through the site's",
           ctx do
        input = %{site_id: ctx.site.id, answers: %{}, try: true}

        {:ok, kept_try} =
          MishkaAutomation.master_create_from_template("check_addresses", input,
            actor: ctx.master
          )

        {:ok, dropped_try} =
          MishkaAutomation.master_create_from_template("check_addresses", input,
            actor: ctx.master
          )

        assert {:ok, %{template_try: false}} = Scope.update(kept_try, :keep_template, ctx.master)
        assert :ok = Scope.destroy(dropped_try, :drop_template_try, ctx.master)

        {:ok, own} =
          MishkaAutomation.create_from_template(
            "check_addresses",
            %{answers: %{}, try: true},
            ctx.opts
          )

        assert {:error, _master_only} =
                 own
                 |> Ash.Changeset.for_update(:master_keep_template, %{}, actor: ctx.admin)
                 |> Ash.update()

        assert {:ok, %{template_try: false}} = Scope.update(own, :keep_template, ctx.admin)
      end

      test "Trigger: a master adds, edits, switches, removes, brings back and tests one; a site admin on their own site",
           ctx do
        %{master: master, workflow: workflow} = ctx
        topic = subscribe("automation:trigger:#{workflow.id}")
        signal = %{workflow_id: workflow.id, type: "signal", settings: %{"name" => "x"}}

        assert {:ok, trigger} = Scope.create(Trigger, :add, signal, master, ctx.site.id)
        assert trigger.site_id == ctx.site.id
        heard(topic, trigger.id)

        assert {:ok, edited} = Scope.update(trigger, :edit, %{settings: %{"name" => "y"}}, master)
        assert edited.settings["name"] == "y"
        assert {:ok, %{on: false} = off} = Scope.update(edited, :switch, %{on: false}, master)
        assert {:ok, removed} = Scope.update(off, :remove, master)
        assert %DateTime{} = removed.removed_at
        assert {:ok, %{removed_at: nil} = back} = Scope.update(removed, :bring_back, master)
        assert {:ok, _tested} = Scope.update(back, :send_test, master)

        assert {:error, _master_only} =
                 Trigger
                 |> Ash.Changeset.for_create(:master_add, Map.put(signal, :site_id, ctx.site.id),
                   actor: ctx.admin
                 )
                 |> Ash.create()

        assert {:ok, own} = Scope.create(Trigger, :add, signal, ctx.admin, ctx.site.id)
        assert {:ok, _off} = Scope.update(own, :switch, %{on: false}, ctx.admin)

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.add_trigger(signal, actor: ctx.reader, tenant: ctx.site.id)

        if ctx.other do
          assert {:error, %Ash.Error.Forbidden{}} =
                   MishkaAutomation.add_trigger(signal, actor: ctx.admin, tenant: ctx.other.id)
        end
      end

      test "Decisions: a master answers, gives and takes back a card on its site; a site admin through the site's",
           ctx do
        %{master: master} = ctx
        topic = subscribe("automation:wait:#{ctx.site.id}:changed")
        {card, _run} = waiting_card(ctx)

        assert {:ok, given} =
                 Scope.update(card, :give, %{to_id: ctx.admin.id, note: "Yours"}, master)

        assert given.given_to_id == ctx.admin.id
        heard(topic, card.id)

        assert {:ok, %{given_to_id: nil} = back} = Scope.update(given, :take_back, master)

        assert {:error, _master_only} =
                 back
                 |> Ash.Changeset.for_update(:master_answer, %{answer: %{"answer" => "approved"}},
                   actor: ctx.admin
                 )
                 |> Ash.update()

        assert {:error, _not_theirs} =
                 Scope.update(back, :answer, %{answer: %{"answer" => "approved"}}, ctx.reader)

        if ctx.other do
          assert {:error, _other_site} =
                   MishkaAutomation.answer_wait(back, %{"answer" => "approved"},
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end

        assert {:ok, %{state: :answered, answered_by_id: id}} =
                 Scope.update(back, :answer, %{answer: %{"answer" => "approved"}}, master)

        assert id == master.id

        {own, _run} = waiting_card(ctx)

        assert {:ok, %{state: :answered}} =
                 Scope.update(own, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)
      end

      test "Run: a master stops one on its site; a site admin through the site's", ctx do
        {_card, run} = waiting_card(ctx)
        topic = subscribe("automation:run:#{run.id}")

        assert {:error, _master_only} =
                 run
                 |> Ash.Changeset.for_update(:master_cancel, %{}, actor: ctx.admin)
                 |> Ash.update()

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.cancel_run(run, %{}, actor: ctx.reader, tenant: ctx.site.id)

        assert {:ok, %{state: :cancelled, stopped_by_id: id}} =
                 Scope.update(run, :cancel, %{reason: "Stop"}, ctx.master)

        assert id == ctx.master.id
        heard(topic, run.id)

        {_card, own} = waiting_card(ctx)
        assert {:ok, %{state: :cancelled}} = Scope.update(own, :cancel, %{}, ctx.admin)

        assert {:error, _master_only} =
                 Run
                 |> Ash.Changeset.for_create(
                   :master_start_from,
                   %{run_id: own.id, site_id: ctx.site.id},
                   actor: ctx.admin
                 )
                 |> Ash.create()
      end

      test "Saved template: a master saves, renames, refreshes and removes one on the site named; a site admin on their own",
           ctx do
        %{master: master, workflow: workflow} = ctx
        topic = subscribe("automation:template:#{ctx.site.id}:changed")
        params = %{workflow_id: workflow.id, name: "Home", who: :site}

        assert {:ok, saved} =
                 Scope.create(SavedTemplate, :save_from_workflow, params, master, ctx.site.id)

        assert saved.site_id == ctx.site.id
        heard(topic, saved.id)

        assert {:ok, [listed]} =
                 MishkaAutomation.master_usable_templates(%{site_id: ctx.site.id}, actor: master)

        assert {:ok, %{name: "Home again"} = renamed} =
                 Scope.update(listed, :rename, %{name: "Home again"}, master)

        assert {:ok, refreshed} = Scope.update(renamed, :refresh, master)
        assert :ok = Scope.destroy(refreshed, :destroy, master)
        assert {:ok, []} = MishkaAutomation.usable_templates(%{}, ctx.opts)

        assert {:error, _master_only} =
                 MishkaAutomation.master_save_template(Map.put(params, :site_id, ctx.site.id),
                   actor: ctx.admin
                 )

        assert {:ok, own} = MishkaAutomation.save_template(params, ctx.opts)
        assert {:ok, %{name: "Ours"}} = Scope.update(own, :rename, %{name: "Ours"}, ctx.admin)

        assert {:error, _not_readable} =
                 MishkaAutomation.save_template(params, actor: ctx.reader, tenant: ctx.site.id)

        if ctx.other do
          assert {:ok, []} =
                   MishkaAutomation.master_usable_templates(%{site_id: ctx.other.id},
                     actor: master
                   )

          assert {:error, _other_site} =
                   MishkaAutomation.save_template(params, actor: ctx.admin, tenant: ctx.other.id)
        end
      end

      test "Named draft: a master saves, replaces, copies and deletes one on the workflow's site; a site admin on their own",
           ctx do
        %{master: master, workflow: workflow} = ctx
        topic = subscribe("automation:workflow_draft:#{workflow.id}")
        params = %{workflow_id: workflow.id, name: "Before", draft: workflow.draft}

        assert {:ok, saved} = Scope.create(WorkflowDraft, :save_as, params, master, ctx.site.id)
        assert saved.site_id == ctx.site.id
        heard(topic, saved.id)

        assert {:ok, _replaced} = Scope.update(saved, :replace, %{draft: workflow.draft}, master)

        assert {:ok, copy} =
                 Scope.create(
                   WorkflowDraft,
                   :fork,
                   %{draft_id: saved.id, workflow_id: workflow.id},
                   master,
                   ctx.site.id
                 )

        assert copy.name =~ "copy"
        assert :ok = Scope.destroy(copy, :destroy, master)

        assert {:error, _master_only} =
                 WorkflowDraft
                 |> Ash.Changeset.for_create(
                   :master_save_as,
                   Map.put(params, :site_id, ctx.site.id),
                   actor: ctx.admin
                 )
                 |> Ash.create()

        assert {:ok, own} =
                 Scope.create(
                   WorkflowDraft,
                   :save_as,
                   %{params | name: "Ours"},
                   ctx.admin,
                   ctx.site.id
                 )

        assert :ok = Scope.destroy(own, :destroy, ctx.admin)

        assert {:error, %Ash.Error.Forbidden{}} =
                 MishkaAutomation.save_draft_as(%{params | name: "Read"},
                   actor: ctx.reader,
                   tenant: ctx.site.id
                 )

        if ctx.other do
          assert {:error, _other_site} =
                   MishkaAutomation.save_draft_as(%{params | name: "There"},
                     actor: ctx.admin,
                     tenant: ctx.other.id
                   )
        end
      end
    end
  end
end
