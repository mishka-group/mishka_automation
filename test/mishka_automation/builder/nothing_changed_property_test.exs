# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.NothingChangedPropertyTest do
  @moduledoc """
  A live workflow opened in the builder and saved with no change has nothing to publish, and one
  real change is always named, over every step type, kind of start and way a group runs, drafts written
  in code (which leave out what a default says) and drafts the builder wrote.
  """
  use MishkaAutomation.Test.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Test.FilledSteps
  alias MishkaAutomation.{Version, Workflow}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph

  @runs "NOTHING_CHANGED_RUNS" |> System.get_env("60") |> String.to_integer()

  # A For each and its Join are the group's way to run; these conditions read nothing before them.
  @steps FilledSteps.settings()
         |> Map.drop(~w(for_each join))
         |> Map.put("condition", %{
           "match" => "all",
           "rules" => [%{"path" => "input.paid", "op" => "eq", "value" => true}]
         })
         |> Enum.sort()

  @starts [
    %{"type" => "manual"},
    %{"type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}},
    %{"type" => "webhook", "settings" => %{"verify" => "none"}},
    %{"type" => "event", "settings" => %{"event" => "cms_core:media:any_create"}},
    %{"type" => "signal", "settings" => %{"name" => "order.paid"}}
  ]

  @modes [
    %{},
    %{"mode" => "in_order"},
    %{"mode" => "together", "rules" => %{"join" => "all"}},
    %{"mode" => "for_each", "rules" => %{"items" => "input.id"}},
    %{"level" => 1, "note" => "It asks."},
    %{"x" => 400, "y" => -20}
  ]

  @pipes [
    %{},
    %{"on" => "error"},
    %{"on" => "error", "kind" => "failure"},
    %{"label" => "Then"},
    %{"condition" => %{"value" => "input.paid", "is" => "eq", "compared_with" => "yes"}},
    %{"script" => "input.total > 1"}
  ]

  setup do
    %{site: create_site!()}
  end

  defp drafts do
    gen all(
          starts <- list_of(member_of(@starts), min_length: 1, max_length: 3),
          named? <- boolean(),
          groups <-
            list_of(
              tuple(
                {member_of(@modes), list_of(member_of(@steps), min_length: 1, max_length: 3)}
              ),
              length: length(starts)
            ),
          after_main <- member_of(@modes),
          last <- member_of(@steps),
          pipe <- member_of(@pipes),
          more <- member_of([%{}, limits(), inputs(), %{"metadata" => %{}}])
        ) do
      %{
        "meta" => %{"name" => "Made in code"},
        "triggers" => triggers(starts, named?),
        "groups" =>
          Enum.with_index(groups, fn {mode, _steps}, n -> group("g#{n}", mode) end) ++
            [group("last", after_main)],
        "steps" =>
          Enum.concat(
            Enum.with_index(groups, fn {_mode, steps}, n ->
              Enum.with_index(steps, &step("g#{n}_#{&2}", "g#{n}", &1))
            end)
          ) ++ [step("end", "last", last)],
        "pipes" => [Map.merge(%{"from" => "g0", "to" => "last"}, pipe)]
      }
      |> Map.merge(more)
    end
  end

  # The first start says its group or leaves it out, as a template does; the others have to say it.
  defp triggers(starts, named?) do
    Enum.with_index(starts, fn start, n ->
      case {n, named?} do
        {0, false} -> start
        {0, true} -> Map.put(start, "group", "g0")
        _another -> Map.merge(start, %{"key" => "start_#{n}", "group" => "g#{n}"})
      end
    end)
  end

  defp group(key, mode), do: Map.merge(%{"key" => key, "name" => String.upcase(key)}, mode)

  defp step(id, group, {type, settings}),
    do: %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}

  defp limits, do: %{"limits" => %{"max_run_seconds" => 600, "level" => 3}}

  defp inputs,
    do: %{"inputs" => %{"fields" => [%{"name" => "id", "type" => "text", "label" => "Id"}]}}

  # The live workflow of `draft` and its version, or nil when the draft makes none.
  defp live(draft, site) do
    case Draft.definition(draft, site.id, run_mode: :durable) do
      {:ok, built} ->
        stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()

        %Workflow{
          id: Ash.UUID.generate(),
          site_id: site.id,
          draft: draft,
          run_mode: :durable,
          live_version: %Version{number: 1, definition: stored}
        }

      {:error, _problems} ->
        nil
    end
  end

  defp saved(%{draft: draft} = workflow) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    draft = graph |> Graph.dump() |> Document.to_draft() |> JSON.encode!() |> JSON.decode!()
    %{workflow | draft: draft}
  end

  defp kinds(workflow), do: workflow |> Publishing.changes() |> Enum.map(& &1.kind)

  test "every step type, start and way of a group makes a live workflow here", %{site: site} do
    for {type, _settings} = step <- @steps do
      draft = one(step, hd(@starts), %{})
      assert {^type, %Workflow{}} = {type, live(draft, site)}
    end

    for pipe <- @pipes do
      draft =
        {"delay", %{"seconds" => 1}}
        |> one(hd(@starts), %{})
        |> Map.update!("groups", &(&1 ++ [group("last", %{})]))
        |> Map.update!("steps", &(&1 ++ [step("end", "last", {"delay", %{"seconds" => 1}})]))
        |> Map.put("pipes", [Map.merge(%{"from" => "g0", "to" => "last"}, pipe)])

      assert {^pipe, %Workflow{}} = {pipe, live(draft, site)}
    end

    for start <- @starts, mode <- @modes do
      draft = one({"delay", %{"seconds" => 1}}, start, mode)
      assert {^start, ^mode, %Workflow{}} = {start, mode, live(draft, site)}
    end
  end

  defp one(step, start, mode),
    do: %{
      "meta" => %{"name" => "One"},
      "triggers" => [start],
      "groups" => [group("g0", mode)],
      "steps" => [step("g0_0", "g0", step)]
    }

  property "saved with nothing changed, there is nothing to publish", %{site: site} do
    check all(draft <- drafts(), max_runs: @runs) do
      for draft <- as_kept(draft, site), %{} = workflow <- [live(draft, site)] do
        saved = saved(workflow)
        assert Publishing.changes(workflow) == []
        assert Publishing.changes(saved) == []
        assert Publishing.mark(saved) == Publishing.mark(workflow)
        assert Publishing.changes(saved(saved)) == []
        assert saved |> Map.update!(:draft, &moved/1) |> Publishing.changes() == []
      end
    end
  end

  defp moved(draft),
    do: update_in(draft, ["groups", Access.all()], &Map.merge(&1, %{"x" => 990, "y" => 77}))

  property "one real change is named, and has another mark", %{site: site} do
    check all(
            draft <- drafts(),
            {kind, edit} <- member_of(edits()),
            max_runs: @runs
          ) do
      for %{} = workflow <- [live(draft, site)] do
        edited = workflow |> saved() |> Map.update!(:draft, edit)
        assert kinds(edited) == [kind]
        # The fields are told of the very parts that are named.
        assert edited |> Publishing.changed_fields() |> Enum.map(& &1.kind) |> Enum.uniq() ==
                 kinds(edited)

        refute Publishing.mark(edited) == Publishing.mark(workflow)
      end
    end
  end

  # As code wrote it, and as the publish of it leaves it on the workflow.
  defp as_kept(draft, site) do
    case live(draft, site) do
      %{live_version: %{definition: definition}} -> [draft, Draft.of(definition)]
      nil -> []
    end
  end

  # A change of each kind; the last ones leave a draft that no longer builds.
  defp edits do
    [
      steps_changed: &update_in(&1, ["steps", Access.at(0), "name"], fn _name -> "Renamed" end),
      steps_changed: &put_in(&1, ["steps", Access.at(0), "retry"], %{"max_attempts" => 7}),
      steps_removed: &update_in(&1, ["steps"], fn steps -> Enum.drop(steps, -1) end),
      groups_changed: &put_in(&1, ["groups", Access.at(-1), "note"], "Another note"),
      trigger_changed: &update_in(&1, ["triggers"], fn list -> list ++ [another_start()] end),
      pipes_changed: &put_in(&1, ["pipes"], []),
      settings_changed: &put_in(&1, ["limits", "max_run_seconds"], 77),
      about_changed: &put_in(&1, ["meta", "name"], "Another name"),
      steps_changed: &put_in(&1, ["steps", Access.at(0), "type"], ""),
      steps_removed: &put_in(&1, ["steps"], [])
    ]
  end

  defp another_start, do: %{"type" => "schedule", "settings" => %{"cron" => "1 1 1 1 *"}}

  test "a needed setting that is emptied is a change of its step alone, though nothing builds",
       ctx do
    draft =
      "delay"
      |> then(&one({&1, %{"seconds" => 1}}, hd(@starts), %{}))
      |> Map.update!("steps", fn steps ->
        steps ++ [step("log", "g0", {"flow.log", %{"message" => "Said"}})]
      end)

    workflow = live(draft, ctx.site)

    for emptied <- [%{}, %{"message" => ""}, nil] do
      edited = put_in(workflow.draft, ["steps", Access.at(1), "settings"], emptied)
      workflow = %{workflow | draft: edited}
      assert Draft.definition(edited, ctx.site.id) |> elem(0) == :error
      assert Publishing.changes(workflow) == [%{kind: :steps_changed, names: ["log"]}]
    end
  end
end
