# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SampleInputsTest do
  @moduledoc """
  What the steps of the samples read of their run's input (`MishkaAutomation.Dev.SampleWorkflows`):
  their start hands it, or they ask for it with a value to go on with. A sample is started as its start
  says, and goes through all its steps. The samples a site has already are brought to it by
  `MishkaAutomation.Dev.Samples.renew/2`.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Dev.{Samples, SampleWorkflows}
  alias MishkaAutomation.{Run, TriggerType, Workflow}
  alias MishkaAutomation.Test.StaleVersion
  alias MishkaAutomation.Workflow.Definition

  @due "2026-01-05T06:00:00Z"
  @fillers ["auto_read", "ai_decide", "check_result", "tool_save"]

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    ctx = %{site: site, admin: admin}
    Map.put(ctx, :project, create_project!(opts(ctx)))
  end

  # Every sample, and the design's scale: each kind of workflow at each start.
  defp samples do
    design =
      for kind <- ~w(healthy asks failing running paused draft)a, index <- 0..5 do
        given = %{thing: "invoices", project: "Commerce", owner: :sara, level: 1}

        given
        |> Map.merge(%{name: "#{kind} #{index}", kind: kind, index: index})
        |> SampleWorkflows.design(%{})
      end

    SampleWorkflows.all(%{}, 36) ++ design
  end

  defp heard(%{"type" => "manual"}), do: %{}

  defp heard(%{"type" => "schedule"}),
    do: Map.new(TriggerType.Schedule.gives(), &{&1.name, @due})

  defp heard(%{"type" => type} = start),
    do: SampleWorkflows.signal(type, start["settings"], 0).payload

  # The value a run of `draft` reads at `path`, started with what its start hands and nothing else.
  defp read(%{"triggers" => [start]} = draft, path) do
    heard = heard(start)

    input =
      case draft["inputs"] do
        nil ->
          heard

        # A shape hands on its own names only.
        %{"fields" => fields} ->
          Map.new(fields, &{&1["name"], heard[&1["name"]] || &1["default"]})
      end

    get_in(input, String.split(path, "."))
  end

  defp paths(draft) do
    lists = for %{"rules" => %{"items" => "input." <> path}} <- draft["groups"], do: path
    reads = Enum.flat_map(draft["steps"], &Definition.uses/1)
    Enum.uniq(lists ++ for({"input." <> path, _at} <- reads, do: path))
  end

  test "each value a step reads is handed by its start, or has a value to go on with" do
    missing =
      for %{name: name, draft: draft} <- samples(),
          path <- paths(draft),
          is_nil(read(draft, path)),
          do:
            {name, path,
             Enum.find(draft["inputs"]["fields"] || [], &(&1["name"] == path))["required"]}

    # What nobody can guess is asked for by its name: a start without it is refused with that name.
    assert missing == [
             {"Open an issue from a ticket", "ticket", true},
             {"Route a payment event", "type", true},
             {"Route a payment event", "id", true}
           ]
  end

  test "a sample started as its start says goes through all its steps", ctx do
    healthy =
      for(
        %{draft: draft} = spec <- SampleWorkflows.all(%{}, 36),
        ids(draft) == @fillers,
        do: spec
      )
      |> Enum.uniq_by(&type/1)

    assert Enum.sort(Enum.map(healthy, &type/1)) == ~w(event manual schedule signal webhook)

    for %{draft: %{"triggers" => [start]}} = spec <- healthy do
      run = started!(ctx, made!(ctx, spec), heard(start))
      assert run.state == :succeeded
      assert {spec.name, outcomes(run)} == {spec.name, List.duplicate("true", 4)}
    end
  end

  test "a sample that needs a value is not started without it, and names it", ctx do
    spec = Enum.find(SampleWorkflows.all(%{}, 0), &(&1.name == "Open an issue from a ticket"))

    # Its other step calls a service: this one is about its start.
    draft = Map.update!(spec.draft, "steps", &Enum.take(&1, 1))
    workflow = made!(ctx, spec, draft)

    assert_raise Ash.Error.Invalid, ~r/Ticket/, fn ->
      MishkaAutomation.start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    end
  end

  test "what a card shows is kept with a run, though no start asks for it", ctx do
    spec = Enum.find(SampleWorkflows.all(%{}, 0), &(&1.name == "Close solved tickets"))
    {:run, input, _waits} = hd(spec.now)

    run = Samples.started([workflow_id: made!(ctx, spec).id, input: input] ++ opts(ctx))
    kept = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    assert %{"ticket" => "88301", "card" => %{"title" => "Close ticket 88301" <> _}} = kept.input
  end

  describe "the samples a site has already" do
    # As the seed made it before: each step reads an `item` nobody hands it.
    defp before(%{draft: draft}) do
      path = ["settings", "rules", Access.all(), "path"]

      draft
      |> Map.delete("inputs")
      |> Map.update!("steps", fn steps -> Enum.map(steps, &put_in(&1, path, "input.item")) end)
    end

    # Those an event starts, as "Tag invoices" is.
    defp heard_ones do
      Enum.filter(
        SampleWorkflows.all(%{}, 36),
        &(ids(&1.draft) == @fillers and type(&1) == "event")
      )
    end

    defp scheduled do
      Enum.filter(
        SampleWorkflows.all(%{}, 36),
        &(ids(&1.draft) == @fillers and type(&1) == "schedule")
      )
    end

    defp now(ctx, workflow),
      do: Ash.get!(Workflow, workflow.id, tenant: ctx.site.id, authorize?: false)

    test "read what their start hands once renewed, and are live with it", ctx do
      [spec, other | _more] = scheduled()
      workflow = made!(ctx, spec, before(spec))
      apart = made!(ctx, other, before(other))
      own = made!(ctx, %{spec | name: "A person's own"}, before(spec))
      assert outcomes(started!(ctx, workflow, %{"scheduled_for" => @due})) == ["false"]

      assert Samples.renew(ctx.site.id, [spec.name, own.name]) == %{
               renewed: 1,
               left: %{}
             }

      renewed = now(ctx, workflow)
      assert renewed.live_version_id != workflow.live_version_id
      assert renewed.level == 4

      assert outcomes(started!(ctx, renewed, %{"scheduled_for" => @due})) ==
               List.duplicate("true", 4)

      for untouched <- [apart, own],
          do: assert(now(ctx, untouched).draft == untouched.draft)

      assert Samples.renew(ctx.site.id) == %{renewed: 1, left: %{}}
      assert Samples.renew(ctx.site.id) == %{renewed: 0, left: %{}}
    end

    test "are renewed when their version is of before an update, one a person changed is not",
         ctx do
      [spec, other | _more] = heard_ones()
      workflow = made!(ctx, spec, before(spec))
      changed = made!(ctx, other, before(other))
      for made <- [workflow, changed], do: :ok = StaleVersion.older!(made)

      changed = MishkaAutomation.save_draft!(changed, step_renamed(changed), opts(ctx))

      assert Samples.renew(ctx.site.id) == %{
               renewed: 1,
               left: %{"its draft is not what is live" => [other.name]}
             }

      assert now(ctx, workflow).live_version_id != workflow.live_version_id
      assert now(ctx, changed).draft == changed.draft
    end

    test "are left alone when a person changed them, and named", ctx do
      [spec, other | _more] = scheduled()
      saved = made!(ctx, spec, before(spec))
      published = made!(ctx, other, before(other))
      saved = MishkaAutomation.save_draft!(saved, step_renamed(saved), opts(ctx))

      published =
        published
        |> MishkaAutomation.save_draft!(step_renamed(published), opts(ctx))
        |> MishkaAutomation.publish_workflow!(%{note: "My words"}, opts(ctx))

      assert Samples.renew(ctx.site.id) == %{
               renewed: 0,
               left: %{
                 "its draft is not what is live" => [spec.name],
                 "a person published a version of it" => [other.name]
               }
             }

      for workflow <- [saved, published] do
        assert %{draft: draft, live_version_id: live} = now(ctx, workflow)
        assert {draft, live} == {workflow.draft, workflow.live_version_id}
      end
    end

    test "keep the name, the description and the settings a person gave them", ctx do
      [named, described, set, kept_in_memory, given | _more] = scheduled() ++ heard_ones()
      ada = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      changed =
        for {spec, mine} <- [
              {named, %{name: "My own name"}},
              {described, %{description: "My own words"}},
              {set, %{keep_days: 30}},
              {kept_in_memory, %{run_mode: :memory}},
              {given, %{owner_id: ada.id}}
            ] do
          ctx |> made!(spec, before(spec)) |> settings!(mine, ctx)
        end

      assert Samples.renew(ctx.site.id) == %{
               renewed: 0,
               left: %{
                 "its description was changed" => [described.name],
                 "its settings were changed" => Enum.sort([set.name, given.name]),
                 "its draft is not what is live" => [kept_in_memory.name]
               }
             }

      for workflow <- changed, do: assert(as_left(now(ctx, workflow)) == as_left(workflow))
    end

    test "keep the description and the settings of one that was never published", ctx do
      [described, set, untouched | _more] = scheduled() ++ heard_ones()

      [described, set, _untouched] =
        for {spec, mine} <- [
              {described, %{description: "My own words"}},
              {set, %{keep_days: 30}},
              {untouched, %{}}
            ] do
          %{project_id: ctx.project.id, name: spec.name, draft: before(spec)}
          |> create_workflow!(opts(ctx))
          |> settings!(mine, ctx)
        end

      assert Samples.renew(ctx.site.id) == %{
               renewed: 1,
               left: %{
                 "its description was changed" => [described.name],
                 "its settings were changed" => [set.name]
               }
             }

      for workflow <- [described, set],
          do: assert(as_left(now(ctx, workflow)) == as_left(workflow))
    end
  end

  # As a person saves it in the Settings tab. A site's memory runs are a setting of the whole server, so
  # the run mode is set past the action.
  defp settings!(workflow, %{run_mode: _mode} = changed, _ctx),
    do: Ash.Seed.update!(workflow, changed)

  defp settings!(workflow, changed, ctx),
    do: MishkaAutomation.update_workflow_settings!(workflow, changed, opts(ctx))

  defp as_left(workflow),
    do: Map.take(workflow, [:name, :draft, :live_version_id, :keep_days, :run_mode, :owner_id])

  defp step_renamed(%{draft: draft}),
    do: put_in(draft, ["steps", Access.at(0), "name"], "My own step")

  # Made and published as the seed does.
  defp made!(ctx, spec, draft \\ nil) do
    %{project_id: ctx.project.id, name: spec.name, draft: draft || spec.draft}
    |> create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(%{note: "First version"}, opts(ctx))
    |> at_level!(4)
  end

  defp started!(ctx, workflow, input) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  defp outcomes(run), do: Enum.map(run.data["steps"], fn {_id, step} -> step["outcome"] end)
  defp ids(draft), do: Enum.map(draft["steps"], & &1["id"])
  defp type(%{draft: %{"triggers" => [start]}}), do: start["type"]
end
