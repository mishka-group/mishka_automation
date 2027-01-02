# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChangeNoteTest do
  @moduledoc """
  A model writes the note of a publish (`MishkaAutomation.ChangeNote`,
  `MishkaAutomation.Builder.PublishNote.Writer`): what it is told of the workflow and what it is not, what
  its answer becomes, who gets one and by which model. The model is the stand-in.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]
  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]

  alias MishkaAutomation.Builder.PublishNote.Writer
  alias MishkaAutomation.ChangeNote
  alias MishkaAutomation.Settings.{NoteModel, Providers, Switch}
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Usage

  doctest ChangeNote

  @draft %{
    "meta" => %{"description" => "Waits, then tells the team"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait a moment",
        "settings" => %{"seconds" => 1}
      }
    ]
  }

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    %{models: models} = AI.provider!(stand_in, opts)
    attrs = %{name: "Morning post", project_id: ctx.project.id, draft: @draft}
    workflow = create_workflow!(attrs, opts)
    %{stand_in: stand_in, models: models, workflow: workflow, opts: opts}
  end

  defp live!(ctx) do
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, ctx.opts)
    {:ok, _live} = MishkaAutomation.go_live(ctx.workflow, %{note: "One"}, ctx.opts)
    ctx
  end

  defp draft!(ctx, change) do
    ctx.workflow.id
    |> MishkaAutomation.get_workflow!(ctx.opts)
    |> MishkaAutomation.save_draft!(change.(@draft), ctx.opts)
  end

  defp told(ctx, text) do
    AI.expect_call(ctx.stand_in, {:object, %{"note" => text}})

    # Which model wrote it comes with it, for the line under the field.
    with {:ok, note, %{by: %{"models" => [%{"id" => _id}]}, at: %DateTime{}}} <-
           Writer.write(ctx.workflow.id, ctx.admin),
         do: {:ok, note}
  end

  defp asked(ctx), do: AI.assert_asked(ctx.stand_in).body |> JSON.encode!() |> unmarked()
  defp refute_asked, do: refute_received({:ai_stand_in, _port, _seen})

  defp person!(site, permissions),
    do: create_user_with_permissions!(permissions, site_id: site.id)

  test "it reads what differs from the live version, and no secret", ctx do
    ctx = live!(ctx)

    call = %{
      "id" => "call",
      "group" => "main",
      "type" => "http",
      "name" => "Tell the team",
      "after" => ["wait"],
      "settings" => %{"url" => "https://example.com/hook?token=abc123secret"}
    }

    draft!(ctx, fn draft ->
      draft
      |> put_in(["steps", Access.at(0), "settings", "seconds"], 30)
      |> update_in(["steps"], &(&1 ++ [call]))
    end)

    assert {:ok, "Waits longer, then tells the team."} =
             told(ctx, "Waits longer, then tells the team.")

    asked = asked(ctx)
    assert asked =~ "Step added: Tell the team"
    assert asked =~ "Step changed: Wait a moment"
    assert asked =~ "before: 1 | now: 30"
    assert asked =~ ~r/<<<changes-[0-9a-f]{24}/
    refute asked =~ "abc123secret"
    refute asked =~ "Nobody had it before"
  end

  describe "a start is told by when it starts, and nothing by what the machine writes" do
    defp at(cron, settings \\ %{}) do
      settings = Map.merge(%{"cron" => cron, "missed" => "once", "timezone" => "site"}, settings)
      [%{"key" => "trigger", "type" => "schedule", "settings" => settings}]
    end

    # What the model reads once the workflow with `before` live has `now` in its draft.
    defp read_of(ctx, before, now) do
      workflow = %{
        ctx.workflow
        | live_version: %{definition: Map.merge(@draft, before)},
          draft: Map.merge(@draft, now)
      }

      workflow
      |> MishkaAutomation.Builder.Publishing.changed_fields()
      |> Enum.flat_map(&Writer.lines/1)
      |> Enum.map(&unmarked/1)
    end

    test "from by hand to a schedule, without the cron line and the settings it starts with",
         ctx do
      assert read_of(ctx, %{}, %{"triggers" => at("0 2 * * *")}) == [
               "Start changed: Every night at 02:00",
               "- Starts: before: By hand | now: Every night at 02:00"
             ]
    end

    test "another time, and what else changed in the words of its form", ctx do
      assert read_of(
               ctx,
               %{"triggers" => at("0 2 * * *")},
               %{"triggers" => at("30 14 * * *", %{"missed" => "each"})}
             ) == [
               "Start changed: Every day at 14:30",
               "- Starts: before: Every night at 02:00 | now: Every day at 14:30",
               "- Missed: before: Run once, as soon as it is back | now: Run every missed time"
             ]
    end

    test "a line no words say is a schedule, and is never shown", ctx do
      now = %{"triggers" => at("*/30 8-17 * * 1-5")}

      assert read_of(ctx, %{"triggers" => at("5 8-17 * * 1-5")}, now) == [
               "Start changed: On a schedule",
               "- Cron: changed"
             ]

      assert read_of(ctx, %{"triggers" => at("0 2 * * *")}, now) == [
               "Start changed: On a schedule",
               "- Starts: before: Every night at 02:00 | now: On a schedule"
             ]
    end

    test "a step's type goes by its name, and keys, ids and stored lists are only changed", ctx do
      [wait] = @draft["steps"]
      set = &%{"steps" => [%{wait | "type" => "http", "settings" => &1}]}
      id = Ash.UUID.generate()

      assert ["Step changed: Wait a moment" | typed] = read_of(ctx, %{}, set.(%{}))
      assert "- Type: before: Wait | now: Call a web address" in typed

      assert read_of(
               ctx,
               set.(%{"a" => "not_empty", "b" => id, "c" => "{{input.title}}", "d" => "Hello"}),
               set.(%{"a" => "one_of", "b" => "x", "c" => "Mugs", "d" => "Hi {{input.title}}"})
             ) == [
               "Step changed: Wait a moment",
               "- A: changed",
               "- B: before: something that is gone | now: x",
               "- C: changed",
               "- D: before: Hello | now: Hi {{input.title}}"
             ]
    end
  end

  test "a changed value under a name that reads like a secret is named and never told", ctx do
    headers = &%{"url" => "https://example.com", "headers" => %{"authorization" => &1}}
    call = %{"id" => "call", "group" => "main", "type" => "http", "name" => "Call"}
    with_call = &Map.put(@draft, "steps", [Map.put(call, "settings", headers.(&1))])

    changes =
      MishkaAutomation.Builder.Publishing.changed_fields(%{
        ctx.workflow
        | live_version: %{definition: with_call.("Basic old-one")},
          draft: with_call.("Basic new-one")
      })

    assert Enum.any?(changes, fn change -> Enum.any?(change.fields, & &1.hidden?) end)

    AI.expect_call(ctx.stand_in, {:object, %{"note" => "Calls with another key."}})

    assert {:ok, _note, _wrote} =
             ChangeNote.write(%{
               site_id: ctx.site.id,
               actor: ctx.admin,
               of: "a workflow",
               changes: Enum.flat_map(changes, &Writer.lines/1)
             })

    asked = asked(ctx)
    assert asked =~ "its value is hidden"
    refute asked =~ "old-one"
    refute asked =~ "new-one"
  end

  test "a workflow that was never published is told by what it does", ctx do
    assert {:ok, "Waits a moment."} = told(ctx, "Waits a moment.")
    asked = asked(ctx)
    assert asked =~ "Waits, then tells the team"
    assert asked =~ "Starts: By hand"
    assert asked =~ "Step: Wait a moment ("
    assert asked =~ "Nobody had it before, so say what it does."
    # A small model repeats what it is told: the name, and that it is the first.
    refute asked =~ "Morning post"
    refute asked =~ "It is the first version"
    assert asked =~ "not that this is a new or a first version"
  end

  test "a draft with nothing new in it asks no model", ctx do
    live!(ctx)
    assert {:error, sentence} = Writer.write(ctx.workflow.id, ctx.admin)
    assert unmarked(sentence) == "The draft is the same as v1: there is nothing to publish."
    refute_asked()
  end

  test "an answer that is too long, in Markdown or in quotes still fits the field", ctx do
    long = String.duplicate("Asks the editor before it sends the mail to everyone ", 6)
    assert {:ok, note} = told(ctx, long)
    assert String.length(note) <= 160
    assert String.ends_with?(note, "…")

    first =
      "It now asks an editor before the mail goes out to everybody on the list, every morning."

    assert {:ok, ^first} = told(ctx, first <> " " <> long)
    assert {:ok, "Asks an editor first."} = told(ctx, ~s("**Asks an editor** first."))
    assert {:error, sentence} = told(ctx, "**")
    assert sentence =~ "gave no answer"
  end

  test "a refusal, no answer in time and no model each say why", ctx do
    for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
    assert {:error, sentence} = Writer.write(ctx.workflow.id, ctx.admin)
    assert unmarked(sentence) == "The model stand-in-small refused to answer."

    kept = Application.get_env(:mishka_automation, ChangeNote)
    on_exit(fn -> put_config(kept) end)
    put_config(timeout: 100)
    AI.expect_call(ctx.stand_in, {:hold, {:object, %{"note" => "Late."}}})
    assert {:error, sentence} = Writer.write(ctx.workflow.id, ctx.admin)
    assert sentence == "The model took too long. Try again."
    assert_receive {:ai_stand_in_held, _port, held}
    AIStandIn.release(held)

    elsewhere = create_site!()
    admin = person!(elsewhere, ["admin:dashboard:automation:*"])
    asked = %{site_id: elsewhere.id, actor: admin, of: "a workflow", changes: ["Step added: A"]}
    assert {:error, sentence} = ChangeNote.write(asked)
    assert sentence == "This site has no model for it. Set one in Settings first."
    assert {:error, :no_model, ^sentence} = ChangeNote.standing(elsewhere.id, admin)
  end

  defp put_config(nil), do: Application.delete_env(:mishka_automation, ChangeNote)
  defp put_config(config), do: Application.put_env(:mishka_automation, ChangeNote, config)

  describe "the model that writes it" do
    test "a person picks another of the site's, and its usage names the job", ctx do
      %{"stand-in-small" => small, "stand-in-large" => large} = ctx.models

      assert ChangeNote.models(ctx.site.id) == %{
               models: [{"stand-in-small", small.id}, {"stand-in-large", large.id}],
               default: small.id
             }

      assert {:ok, _note} = told(ctx, "Waits.")
      assert %{body: %{"model" => "stand-in-small"}} = AI.assert_asked(ctx.stand_in)

      AI.expect_call(ctx.stand_in, {:object, %{"note" => "Waits."}})
      assert {:ok, _note, _wrote} = Writer.write(ctx.workflow.id, ctx.admin, large.id)
      assert %{body: %{"model" => "stand-in-large"}} = AI.assert_asked(ctx.stand_in)

      usages = Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)

      assert Enum.sort(Enum.map(usages, &{&1.model, &1.job})) == [
               {"stand-in-large", "what_changed"},
               {"stand-in-small", "what_changed"}
             ]
    end

    test "the job's own goes before the default, and is the one of a site that keeps to it",
         ctx do
      %{"stand-in-small" => small, "stand-in-large" => large} = ctx.models
      set = %{"what_changed" => %{"model" => large.id, "effort" => "1", "fallback" => "stop"}}
      {:ok, 1} = Providers.save_jobs(ctx.admin, ctx.site.id, set)
      assert %{default: default} = ChangeNote.models(ctx.site.id)
      assert default == large.id

      {:ok, _kept} = NoteModel.put(ctx.admin, ctx.site.id, true)
      refute ChangeNote.picks?(ctx.site.id)

      AI.expect_call(ctx.stand_in, {:object, %{"note" => "Waits."}})
      assert {:ok, _note, _wrote} = Writer.write(ctx.workflow.id, ctx.admin, small.id)
      assert %{body: %{"model" => "stand-in-large"}} = AI.assert_asked(ctx.stand_in)
    end

    test "one of another site, or that no job may take, is refused and not asked", ctx do
      other = create_site!()
      theirs = person!(other, ["admin:dashboard:automation:*"])

      %{models: %{"stand-in-small" => foreign}} =
        AI.provider!(ctx.stand_in, actor: theirs, tenant: other.id)

      %{models: %{"untried" => untried}} =
        AI.provider!(ctx.stand_in, ctx.opts ++ [models: ["untried"], conformed: false])

      for id <- [foreign.id, untried.id] do
        assert {:error, sentence} = Writer.write(ctx.workflow.id, ctx.admin, id)
        assert sentence == "This site may not use that model. Pick another one."
      end

      refute_asked()
    end
  end

  describe "who gets one" do
    test "only a person who may publish the workflow", ctx do
      reader = person!(ctx.site, ["admin:dashboard:automation:workflow"])
      seat = %{project_id: ctx.project.id, user_id: reader.id, role: :viewer}
      MishkaAutomation.add_member!(seat, ctx.opts)
      stranger = person!(create_site!(), ["admin:dashboard:automation:*"])

      assert {:error, "A project publisher publishes it."} =
               Writer.write(ctx.workflow.id, reader)

      assert {:error, "This workflow could not be read."} =
               Writer.write(ctx.workflow.id, stranger)

      refute_asked()
    end

    test "a master gets one of the workflow's own site", ctx do
      AI.expect_call(ctx.stand_in, {:object, %{"note" => "Waits."}})

      assert {:ok, "Waits.", _wrote} =
               Writer.write(ctx.workflow.id, create_admin("note@example.com"))
    end
  end

  test "it stands ready in three queries, and not while a budget is spent or Automation is off",
       ctx do
    site = ctx.site
    {standing, asked} = queries(fn -> ChangeNote.standing(site.id, ctx.admin) end)
    assert standing == :ok
    assert [_model, _step_types, _budgets] = asked
    budget!(site, actor: ctx.admin, cap: 1)
    usage!(site, cost: "2")
    assert {:error, :held, sentence} = ChangeNote.standing(site.id, ctx.admin)
    assert sentence == "Held: the site's budget of the month is spent."
    {:ok, _why} = Switch.off(ctx.admin, site.id, "Maintenance")
    assert {:error, :off, sentence} = ChangeNote.standing(site.id, ctx.admin)
    assert sentence == "Automation is switched off on this site."
    refute_asked()
  end
end
