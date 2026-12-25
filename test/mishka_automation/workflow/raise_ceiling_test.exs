# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.RaiseCeilingTest do
  @moduledoc """
  "May raise a workflow up to" (#37, #62): the site's owner gives a publisher a ceiling in the role
  window, which another publisher cannot, and any other role clears; with Undo like any role edit.
  A publisher with a ceiling raises a workflow of their project up to it and no further, with a
  clear reason; a request to go up is sent only to someone who may raise it that far. The owner
  and the masters keep every right.
  """
  use MishkaAutomation.Test.Case, async: true

  require Ash.Query

  alias MishkaAutomation.People.AccessForm
  alias MishkaAutomation.{ProjectMember, Scope, Wait, Workflow}
  alias MishkaAutomation.Workflow.Trust

  @lines ~w(scope failures silent undo)
  @areas ["admin:dashboard:automation:workflow", "admin:dashboard:automation:project"]

  setup do
    %{site: site, admin: owner, project: project, workflow: workflow} = live_workflow()
    raiser = create_user_with_permissions!(@areas, site_id: site.id)
    asker = create_user_with_permissions!(@areas, site_id: site.id)

    for person <- [raiser, asker] do
      {:ok, _member} =
        MishkaAutomation.add_member(
          %{project_id: project.id, user_id: person.id, role: :publisher},
          actor: owner,
          tenant: site.id
        )
    end

    %{
      site: site,
      owner: owner,
      project: project,
      workflow: workflow,
      raiser: raiser,
      asker: asker,
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  defp save(ctx, actor, attrs) do
    params =
      Map.merge(
        %{user_id: ctx.raiser.id, project_id: ctx.project.id, role: :publisher, may_answer: true},
        attrs
      )

    AccessForm
    |> Ash.Changeset.for_create(:save, params, actor: actor, tenant: ctx.site.id)
    |> Ash.create()
  end

  defp member(ctx, user) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^user.id and project_id == ^ctx.project.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp earned!(ctx) do
    repo = AshPostgres.DataLayer.Info.repo(Workflow, :mutate)

    %{rows: [[first]]} =
      repo.query!(
        "SELECT COALESCE(max(number), 0) + 1 FROM mishka_automation_runs WHERE workflow_id = $1",
        [Ecto.UUID.dump!(ctx.workflow.id)]
      )

    for index <- 0..(Trust.rule(nil).runs - 1) do
      repo.query!(
        """
        INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
        VALUES ($1, $2, 'succeeded', false, $3, (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $4),
                (clock_timestamp() AT TIME ZONE 'UTC') + make_interval(secs => $4))
        """,
        [
          Ecto.UUID.dump!(ctx.site.id),
          Ecto.UUID.dump!(ctx.workflow.id),
          first + index,
          index / 1_000_000
        ]
      )
    end

    ctx
  end

  defp fresh(ctx), do: Ash.get!(Workflow, ctx.workflow.id, tenant: ctx.site.id, authorize?: false)

  defp ask(ctx, to) do
    Scope.update(fresh(ctx), :ask_level, %{to_id: to.id, reason: "Quiet for weeks."}, ctx.asker)
  end

  defp card(ctx) do
    Wait
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and purpose == :level and state == :open)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp recorded(card, person) do
    card =
      Enum.reduce(@lines, card, fn line, card ->
        {:ok, put} = Scope.update(card, :put_evidence, %{line: line, text: "Seen."}, person)
        put
      end)

    until = DateTime.add(DateTime.utc_now(), 30, :day)
    {:ok, put} = Scope.update(card, :put_evidence, %{line: "expiry", until: until}, person)
    put
  end

  defp approve(card, person),
    do: Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, person)

  describe "the role window" do
    test "the owner gives a publisher a ceiling; Undo puts the old one back", ctx do
      {:ok, saved} = save(ctx, ctx.owner, %{raise_to: 3})
      assert member(ctx, ctx.raiser).raise_to == 3
      assert saved.was_raise_to == nil

      {:ok, changed} = save(ctx, ctx.owner, %{raise_to: 0})
      assert member(ctx, ctx.raiser).raise_to == nil

      :ok = AccessForm.undo(changed, ctx.owner)
      assert member(ctx, ctx.raiser).raise_to == 3
    end

    test "another publisher cannot give one, keeps it when not asked, and another role clears it",
         ctx do
      {:ok, _saved} = save(ctx, ctx.owner, %{raise_to: 3})

      assert {:error, error} = save(ctx, ctx.asker, %{raise_to: 4})
      assert Exception.message(error) =~ "Only the site's owner may say how far"
      assert member(ctx, ctx.raiser).raise_to == 3

      {:ok, _kept} = save(ctx, ctx.asker, %{may_answer: false})
      assert member(ctx, ctx.raiser).raise_to == 3

      {:ok, _kept} = save(ctx, ctx.asker, %{raise_to: 0})
      assert member(ctx, ctx.raiser).raise_to == 3

      {:ok, _lowered} = save(ctx, ctx.asker, %{role: :editor})
      assert member(ctx, ctx.raiser).raise_to == nil
    end

    test "the field is offered for a publisher, to the owner and a master only", ctx do
      state = fn user, role -> %{current_user: user, field_values: %{role: role}} end

      assert AccessForm.offers_ceiling?(state.(ctx.owner, "publisher"))
      assert AccessForm.offers_ceiling?(state.(ctx.master, "publisher"))
      refute AccessForm.offers_ceiling?(state.(ctx.owner, "editor"))
      refute AccessForm.offers_ceiling?(state.(ctx.asker, "publisher"))
    end
  end

  describe "raising" do
    setup ctx do
      {:ok, _saved} = save(ctx, ctx.owner, %{raise_to: 3})
      earned!(ctx)
    end

    test "a request goes only to people who may raise it that far", ctx do
      ids = fn level ->
        ctx.site.id |> Trust.raisers(ctx.project.id, level) |> Enum.map(& &1.id)
      end

      assert ctx.raiser.id in ids.(3)
      assert ctx.owner.id in ids.(3)
      assert ctx.master.id in ids.(3)
      refute ctx.raiser.id in ids.(4)
      refute ctx.asker.id in ids.(3)
      refute ctx.raiser.id in Trust.raisers(ctx.site.id)

      assert {:error, error} = ask(ctx, ctx.asker)
      assert unmarked(Exception.message(error)) =~ "Choose a person who may raise it to level 3."
      assert {:ok, _asked} = ask(ctx, ctx.raiser)
    end

    test "the people who may raise are found in the database, never every user of the site",
         ctx do
      cms_admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      for _ <- 1..4, do: create_user_with_permissions!(@areas, site_id: ctx.site.id)

      repo = Application.fetch_env!(:mishka_cms_core, :repo)
      test = self()
      handler = "raisers-rows-#{inspect(test)}"

      :ok =
        :telemetry.attach(
          handler,
          repo.config()[:telemetry_prefix] ++ [:query],
          fn _event, _measurements, meta, _config ->
            with true <- test in [self() | Process.get(:"$callers", [])],
                 "users" <- meta[:source],
                 {:ok, %{num_rows: rows}} <- meta[:result],
                 do: send(test, {:users_read, rows})
          end,
          nil
        )

      raisers =
        try do
          Trust.raisers(ctx.site.id, ctx.project.id, 3)
        after
          :telemetry.detach(handler)
        end

      ids = Enum.map(raisers, & &1.id)
      assert Enum.sort(ids) == Enum.sort(Enum.uniq(ids))
      assert cms_admin.id in ids and ctx.raiser.id in ids and ctx.master.id in ids
      assert_received {:users_read, rows}
      assert rows == length(raisers)
    end

    test "a publisher raises up to their ceiling", ctx do
      {:ok, _asked} = ask(ctx, ctx.raiser)
      card = ctx |> card() |> recorded(ctx.raiser)

      assert {:ok, done} = approve(card, ctx.raiser)
      assert fresh(ctx).level == 3

      assert {:ok, open} = Scope.update(done, :undo_level_answer, %{}, ctx.raiser)
      assert fresh(ctx).level == 2
      assert {:ok, _again} = approve(open, ctx.raiser)
      assert fresh(ctx).level == 3

      refused =
        Scope.update(
          fresh(ctx),
          :raise_level,
          %{level: 4, until: DateTime.add(DateTime.utc_now(), 10, :day)},
          ctx.raiser
        )

      assert {:error, %Ash.Error.Forbidden{}} = refused
    end

    test "past their ceiling the answer is refused with the reason", ctx do
      Ash.Seed.update!(fresh(ctx), %{level: 3})
      {:ok, _asked} = ask(ctx, ctx.owner)
      card = ctx |> card() |> recorded(ctx.owner)

      assert {:error, error} = approve(card, ctx.raiser)

      assert unmarked(Exception.message(error)) =~
               "You may raise a workflow up to level 3. This request asks for level 4."

      assert {:error, error} = approve(card, ctx.asker)
      assert unmarked(Exception.message(error)) =~ "Only a person who may raise levels answers"

      assert {:ok, _done} = approve(card, ctx.owner)
      assert fresh(ctx).level == 4
    end

    test "a publisher with a ceiling may not raise anyway: the full evidence is needed", ctx do
      {:ok, _asked} = ask(ctx, ctx.raiser)
      card = card(ctx)

      assert {:error, error} =
               Scope.update(
                 card,
                 :answer,
                 %{answer: %{"answer" => "approved"}, anyway: "Trust me"},
                 ctx.raiser
               )

      assert Exception.message(error) =~
               "Only a master or the site's owner may raise a workflow without full evidence."

      assert fresh(ctx).level == 2
    end

    test "a master raises past any ceiling", ctx do
      {:ok, _asked} = ask(ctx, ctx.master)
      card = ctx |> card() |> recorded(ctx.master)

      assert {:ok, _done} = approve(card, ctx.master)
      assert fresh(ctx).level == 3
    end
  end
end
