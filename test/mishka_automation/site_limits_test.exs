# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.CardLimitRow do
  @moduledoc false
  def call(%{rows: rows} = data) do
    row = %{
      name: "test_extension.card_hours",
      key: "automation.test_extension.card_hours",
      type: :integer,
      label: "A decision card ends after",
      unit: "hours",
      scale: 3600,
      min: 1,
      max: 720,
      default: 24,
      order: 40
    }

    {:reply, %{data | rows: rows ++ [row, %{name: "broken"}, %{row | key: "blog.x", name: "x"}]}}
  end
end

defmodule MishkaAutomation.SiteLimitsTest do
  @moduledoc """
  A site's limits: each checked against its range, saved as the person who changed them, read by
  the engine for that site only, and put back to the defaults. Another extension adds its own row.
  A published draft keeps only what a person typed, so a site's run limit holds for it.
  """
  # The settings cache and the app config are every test's; a plugin row rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.CallCap
  alias MishkaAutomation.Resources.Validations.MayDelete
  alias MishkaAutomation.Settings.Defaults

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Settings

  setup :automation_site

  setup do
    other = create_site!()

    %{
      other: other,
      admin_of_other:
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    }
  end

  defp draft(groups \\ nil) do
    %{
      "meta" => %{"name" => "Ops"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups || [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => (groups && hd(groups)["key"]) || "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp row(rows, name), do: Enum.find(rows, &(&1.name == name))

  defp published!(ctx, draft \\ draft()) do
    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
  end

  describe "the limits" do
    test "every value is checked against its range, and a refused save keeps nothing", ctx do
      rows = SiteLimits.rows(ctx.site.id)

      assert {:error, refused} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
                 "longest_run" => "a",
                 "loop_items" => 0,
                 "journal_days" => "30"
               })

      assert unmarked(refused["longest_run"]) == "A whole number is needed."
      assert unmarked(refused["loop_items"]) =~ "Between 1 and"
      refute Map.has_key?(refused, "journal_days")
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a saved limit is what the engine reads for that site only, and the defaults come back",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      ref = watch_telemetry([SiteLimits.saved_event()])

      assert {:ok, _values} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
                 "longest_run" => "2",
                 "count_waiting" => true,
                 "loop_items" => "50",
                 "journal_days" => 30
               })

      assert_receive {_event, ^ref, %{rows: 4}, %{outcome: :saved}}

      assert %{runs: %{max_seconds: 7200, count_waiting: true}, groups: %{max_items: 50}} =
               Defaults.get(ctx.site.id)

      assert %{runs: %{max_seconds: 86_400}, groups: %{max_items: 1000}} =
               Defaults.get(ctx.other.id)

      assert %{"longest_run" => 2, "count_waiting" => true, "loop_items" => 50} =
               SiteLimits.values(rows, ctx.site.id)

      assert {:ok, _same} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"longest_run" => 2})
      assert_receive {_event, ^ref, %{rows: 0}, %{outcome: :saved}}

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert %{runs: %{max_seconds: 86_400, count_waiting: false}} = Defaults.get(ctx.site.id)
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "steps at once is a row of the site's limits, read by the engine for that site only",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      assert %{label: "Steps at once on this site", default: 4} = row(rows, "steps_at_once")
      assert %{label: "Steps at once on each site"} = row(SiteLimits.rows(nil), "steps_at_once")

      assert {:error, %{"steps_at_once" => _range}} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"steps_at_once" => 0})

      assert {:ok, _values} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"steps_at_once" => "2"})

      assert Defaults.steps_at_once(ctx.site.id) == 2
      assert Defaults.steps_at_once(ctx.other.id) == 4

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert Defaults.steps_at_once(ctx.site.id) == 4
    end

    test "memory runs at once and a second are rows of the site's limits, held to the node's share",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      share = Defaults.memory_share(Defaults.shipped().ceilings)

      assert %{label: "Memory runs at once on this site", default: 500, max: ^share} =
               row(rows, "memory_at_once")

      assert %{label: "Memory runs at once on each site"} =
               row(SiteLimits.rows(nil), "memory_at_once")

      assert %{default: 2000} = row(rows, "memory_per_second")

      assert {:error, %{"memory_at_once" => _range}} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"memory_at_once" => share + 1})

      assert {:ok, _values} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{
                 "memory_at_once" => "40",
                 "memory_per_second" => "90"
               })

      assert %{at_once: 40, per_second: 90} = Defaults.memory(ctx.site.id)
      assert %{at_once: 500, per_second: 2000} = Defaults.memory(ctx.other.id)

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert %{at_once: 500} = Defaults.memory(ctx.site.id)
    end

    test "back to the defaults removes the site's own values, so it reads every site's again",
         ctx do
      forget_settings([Defaults.setting_keys().at_once, "automation.hub.calls_per_minute"])
      master = create_user_with_permissions!(["admin:dashboard:*"])
      rows = SiteLimits.rows(ctx.site.id)
      ref = watch_telemetry([SiteLimits.saved_event()])

      assert {:ok, _all} =
               SiteLimits.save(master, nil, SiteLimits.rows(nil), %{
                 "at_once" => 7,
                 "hub_calls" => 300
               })

      assert {:ok, _own} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"at_once" => 3, "hub_calls" => 50})

      assert {:ok, _other} =
               SiteLimits.save(ctx.admin_of_other, ctx.other.id, SiteLimits.rows(ctx.other.id), %{
                 "at_once" => 4
               })

      assert Defaults.at_once(ctx.site.id) == 3

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert_receive {_event, ^ref, %{rows: 2}, %{outcome: :reset, site_id: site_id}}
      assert site_id == ctx.site.id

      assert Defaults.at_once(ctx.site.id) == 7
      assert %{"at_once" => 7, "hub_calls" => 300} = SiteLimits.values(rows, ctx.site.id)
      assert Settings.get_own(Defaults.setting_keys().at_once, :none, ctx.site.id) == :none
      assert Defaults.at_once(ctx.other.id) == 4

      assert :ok = SiteLimits.reset(ctx.admin, ctx.site.id, rows)
      assert_receive {_event, ^ref, %{rows: 0}, %{outcome: :reset}}
    end

    test "on All sites a master's reset removes every site's values, and a site's own stays",
         ctx do
      forget_settings([Defaults.setting_keys().at_once])
      master = create_user_with_permissions!(["admin:dashboard:*"])
      every = SiteLimits.rows(nil)

      assert {:ok, _all} = SiteLimits.save(master, nil, every, %{"at_once" => 7})

      assert {:ok, _own} =
               SiteLimits.save(ctx.admin, ctx.site.id, SiteLimits.rows(ctx.site.id), %{
                 "at_once" => 3
               })

      assert {:error, _refused} = SiteLimits.reset(ctx.admin, nil, every)
      assert Defaults.at_once(ctx.other.id) == 7

      assert :ok = SiteLimits.reset(master, nil, every)
      assert Defaults.at_once(ctx.other.id) == Defaults.shipped().runs.at_once
      assert Defaults.at_once(ctx.site.id) == 3
    end

    test "a row that names this site says each site on All sites", ctx do
      label = fn rows -> Enum.find(rows, &(&1.name == "at_once")).label end

      assert label.(SiteLimits.rows(ctx.site.id)) == "Runs at once on this site"
      assert label.(SiteLimits.rows(nil)) == "Runs at once on each site"
    end

    test "the form refuses a number left empty under its row, and saves nothing", ctx do
      typed = %{"journal_days" => "40", "count_waiting" => "true"}

      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               MishkaAutomation.Settings.LimitsForm
               |> Ash.Changeset.for_create(:save, %{limits: typed}, actor: ctx.admin)
               |> Ash.create()

      refused = Map.new(errors, &{&1.field, &1.message})
      assert refused["loop_items"] == "A whole number is needed."
      refute Map.has_key?(refused, "journal_days")
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a site's items in one loop fill a group that sets none when it is published", ctx do
      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"loop_items" => 7})

      group = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items"}
      }

      workflow = published!(ctx, draft([group]))
      version = MishkaAutomation.get_version!(workflow.live_version_id, opts(ctx))
      join = Enum.find(version.definition["steps"], &(&1["type"] == "join"))

      assert join["settings"]["max_items"] == 7
    end

    test "a site's starts in one workflow refuse a draft with more triggers", ctx do
      step = fn id, group ->
        %{
          "id" => id,
          "group" => group,
          "type" => "delay",
          "name" => id,
          "settings" => %{"seconds" => 1}
        }
      end

      two = %{
        "meta" => %{"name" => "Two starts"},
        "triggers" => [
          %{"type" => "manual"},
          %{"type" => "manual", "key" => "trigger_2", "group" => "second"}
        ],
        "groups" => [
          %{"key" => "first", "name" => "First"},
          %{"key" => "second", "name" => "Second"}
        ],
        "steps" => [step.("a", "first"), step.("b", "second")]
      }

      assert {:ok, _definition} = MishkaAutomation.Workflow.Draft.definition(two, ctx.site.id)

      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"starts" => 1})

      assert {:error, [%{field: :triggers, message: message}]} =
               MishkaAutomation.Workflow.Draft.definition(two, ctx.site.id)

      assert unmarked(message) =~ "at most 1"
      assert {:ok, _other_site} = MishkaAutomation.Workflow.Draft.definition(two, nil)

      assert {:error, %{"starts" => _refused}} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"starts" => 21})
    end

    @tag :capture_log
    test "another extension adds its row; a malformed one or one outside automation. is dropped",
         ctx do
      plug_in(SiteLimits.event(), MishkaAutomation.Test.CardLimitRow)

      all = ctx.site.id |> SiteLimits.rows() |> Enum.map(& &1.name)
      {hub, names} = Enum.split_with(all, &String.starts_with?(&1, "hub."))

      assert Enum.sort(hub) ==
               Enum.sort(Enum.map(MishkaAutomation.Hooks.HubLimits.rows(), & &1.name))

      assert names == [
               "agent_rounds",
               "assistant_calls",
               "assistant_cost",
               "loop_items",
               "fix_rounds",
               "longest_run",
               "test_extension.card_hours",
               "at_once",
               "steps_at_once",
               "calls_at_once",
               "event_depth",
               "refused_before_skip",
               "card_hours",
               "journal_days",
               "receipt_days",
               "receipt_evidence_days",
               "delete_after_days",
               "eval_month",
               "eval_days",
               "case_days",
               "hub_calls",
               "hub_messages",
               "hub_waiting_key",
               "hub_waiting_person",
               "starts",
               "count_waiting",
               "own_mail",
               "scripts_on",
               "script_seconds",
               "script_memory",
               "memory_at_once",
               "memory_per_second",
               "answer_max_ms",
               "knowledge_candidates",
               "knowledge_ef_search",
               "knowledge_search_days",
               "knowledge_meaning_floor",
               "knowledge_words_weight",
               "lesson_letters",
               "learning_month",
               "page_bytes"
             ]

      rows = SiteLimits.rows(ctx.site.id)

      assert {:ok, _} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"test_extension.card_hours" => 3})

      assert MishkaCmsCore.Settings.get("automation.test_extension.card_hours", nil, ctx.site.id) ==
               10_800
    end
  end

  describe "a server's limit" do
    setup do
      on_exit(fn -> Settings.put(CallCap.key(), nil) end)
      %{master: create_user_with_permissions!(["admin:dashboard:*"])}
    end

    test "is a row on All sites only, and its words follow the server's database pool", ctx do
      refute ctx.site.id |> SiteLimits.rows() |> row("calls_on_server")

      assert %{default: 50, max: 1_000, note: note} =
               row(SiteLimits.rows(nil), "calls_on_server")

      advised = 10 * Defaults.connections()
      assert unmarked(note) =~ "Advised here: #{advised}"
      assert unmarked(note) =~ "above #{2 * advised}"
    end

    test "is kept by a master for every server, never above its ceiling", ctx do
      rows = SiteLimits.rows(nil)

      assert {:error, %{"calls_on_server" => refused}} =
               SiteLimits.save(ctx.master, nil, rows, %{"calls_on_server" => 1_001})

      assert unmarked(refused) =~ "Between 1 and"
      assert {:ok, _values} = SiteLimits.save(ctx.master, nil, rows, %{"calls_on_server" => 120})
      assert CallCap.get() == 120
      assert SiteLimits.values(rows, nil)["calls_on_server"] == 120

      assert :ok = SiteLimits.reset(ctx.master, nil, rows)
      assert CallCap.get() == CallCap.shipped()
    end
  end

  describe "a site's limit caps a workflow's own" do
    defp seconds_left(ctx, own) do
      workflow = ctx |> published!() |> Ash.Seed.update!(%{max_run_seconds: own})
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      DateTime.diff(run.deadline_at, DateTime.utc_now(), :second)
    end

    test "run time (lower is stricter, 0 is no limit): the shorter one holds, and no limit on one side takes the other" do
      limit = fn own, site -> Defaults.run_limit(own, %{runs: %{max_seconds: site}}) end

      assert limit.(nil, 3600) == 3600
      assert limit.(600, 3600) == 600
      assert limit.(86_400, 3600) == 3600
      assert limit.(0, 3600) == 3600
      assert limit.(600, 0) == 600
      assert limit.(nil, 0) == nil
      assert limit.(0, 0) == nil
    end

    test "a run of a workflow whose own limit is longer, or none, ends by its site's", ctx do
      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"longest_run" => 1})

      assert seconds_left(ctx, 86_400) in 3590..3600
      assert seconds_left(ctx, 0) in 3590..3600
      assert seconds_left(ctx, 600) in 590..600
    end

    test "items in one loop (lower is stricter): a group's own longer list is held to its site's",
         ctx do
      group = %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items", "max_items" => 50}
      }

      workflow = published!(ctx, draft([group]))
      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"loop_items" => 3})

      run = start_run!(%{workflow_id: workflow.id, input: %{"items" => [1, 2, 3, 4]}}, opts(ctx))
      drain()
      run = MishkaAutomation.get_run!(run.id, opts(ctx))

      assert run.state == :failed
      assert run.error =~ "4 items, more than the limit of 3"
    end
  end

  test "a published draft keeps only the limits a person typed, so the site's run limit holds",
       ctx do
    workflow = published!(ctx)
    refute Map.has_key?(workflow.draft["limits"] || %{}, "max_run_seconds")

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"longest_run" => 1})
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    assert DateTime.diff(run.deadline_at, DateTime.utc_now(), :second) in 3590..3600
  end

  test "the site's own wait decides when an archived workflow with runs may be deleted", ctx do
    workflow = published!(ctx)
    start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    {:ok, archived} = MishkaAutomation.archive_workflow(workflow, %{reason: "Old"}, opts(ctx))

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_workflows SET archived_at = $1 WHERE id = $2",
      [DateTime.add(DateTime.utc_now(), -12, :day), Ecto.UUID.dump!(archived.id)]
    )

    archived = MishkaAutomation.get_workflow!(archived.id, [load: [:run_count]] ++ opts(ctx))

    publisher =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, _waits} = MayDelete.check(archived, publisher)

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"delete_after_days" => 10})

    assert MayDelete.days(ctx.site.id) == 10
    assert MayDelete.days(ctx.other.id) == 90
    assert :ok = MayDelete.check(archived, publisher)
    assert :ok = MishkaAutomation.destroy_workflow(archived, opts(ctx))
  end

  test "the wait row says 0 to 730 days, 90 by default" do
    row = Enum.find(SiteLimits.rows(nil), &(&1.name == "delete_after_days"))
    assert %{min: 0, max: 730, default: 90, unit: "days"} = row
    assert row.key == "automation.workflows.delete_after_days"
  end
end
