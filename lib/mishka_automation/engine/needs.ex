# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Needs do
  @moduledoc """
  What a workflow cannot run without, and what waits while it is missing (#348, ADR 0055). Every reason
  is a plugin (`MishkaAutomation.WaitReason`); this module asks them all and knows none.

  A need is one text, the reason's key and the name of the thing: `"tool:blog:blog_comment:reject"`.

  ## Where it holds

    * **A start.** `of_workflow/2` is what every way from a start surely reaches
      (`MishkaAutomation.Workflow.Ways`), kept with the version when it is published
      (`of_version/2`, `MishkaAutomation.Version` `needs`), so a start reads it with its workflow's own row.
      While one is missing the start waits in the queue of `MishkaAutomation.Triggers.Waiting`
      (`held_for: :needs`), with the version that was live when it came.
    * **A step.** The engine asks before a step runs (`of_step/2`,
      `MishkaAutomation.Engine.Walk`): the run waits there (`MishkaAutomation.Wait`, `purpose: :needs`),
      its earlier steps done and kept.

  A sandbox run waits for nothing: it calls no tool. A memory run cannot wait
  (`MishkaAutomation.Memory.Fire` skips it with the reason).

  ## Going on

  `changed/0`, called by whoever changed something a reason may read, queues one job,
  `MishkaAutomation.Wait :release_needing` (`MishkaAutomation.Engine.Needs.Wake`): it reads what waits,
  asks only about that, and lets go what is back. A workflow that needs something else is not touched,
  and nothing polls. The same job every five minutes is the net under a call that was lost, or never
  made. Whatever begins to wait for something new queues a second look five seconds later, so a thing
  that came back between the question and the commit, on whichever node, is not missed.

  ## Telemetry

    * `[:mishka_cms, :automation_needs, :waiting]` (`waiting_event/0`) when a workflow's starts begin to
      wait for something none of them waited for before, with `:site_id`, `:workflow_id` and `:needs`.
    * `[:mishka_cms, :automation_needs, :back]` (`back_event/0`) when what waited goes on, with the
      measurements `:workflows` and `:steps` and the metadata `:site_id` and `:needs`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Engine.Workers.ReleaseNeeding
  alias MishkaAutomation.{Plugins, Shapes, Version, Wait, Workflow}
  alias MishkaAutomation.WaitReason.Said
  alias MishkaAutomation.Workflow.{Definition, Trigger, Ways}

  @engine %{private: %{ash_oban?: true}}
  @waiting [:mishka_cms, :automation_needs, :waiting]
  @back [:mishka_cms, :automation_needs, :back]
  @again_seconds 5

  @typedoc "One need: a reason's key, a colon and the name of the thing."
  @type need :: String.t()

  @typedoc "Needs that are missing now, each with how it stands (`t:MishkaAutomation.WaitReason.state/0`)."
  @type missing :: %{need() => term()}

  @doc "The telemetry event of starts that begin to wait, see the moduledoc."
  @spec waiting_event() :: [atom()]
  def waiting_event, do: @waiting

  @doc "The telemetry event of what waited going on, see the moduledoc."
  @spec back_event() :: [atom()]
  def back_event, do: @back

  ## What needs what

  @doc "What one step of the workflow, built or as a run keeps it, cannot run without. No query."
  @spec of_step(map(), String.t() | nil) :: [need()]
  def of_step(step, workflow_id), do: of_step(step, workflow_id, reasons())

  defp of_step(step, workflow_id, reasons) do
    step = step |> as_data() |> Map.put("workflow_id", workflow_id)

    for reason <- reasons, name <- asked(reason, :needs, [step], []), do: need(reason, name)
  end

  # As a run keeps it, so a reason reads one shape.
  defp as_data(%{"type" => _type} = step), do: step

  defp as_data(%{id: id, type: type, settings: settings, checks: checks}),
    do: %{
      "id" => id,
      "type" => type,
      "settings" => Shapes.to_data(settings || %{}),
      "checks" => Shapes.to_data(checks || [])
    }

  defp need(reason, name), do: Plugins.key(reason) <> ":" <> name

  @doc """
  What the starts of a built definition cannot run without, as its version keeps it: the keys of the
  reasons that were asked, and the needs of each start that has some.
  """
  @spec of_version(Definition.t(), String.t() | nil) :: map()
  def of_version(%{steps: steps} = definition, workflow_id) do
    reasons = reasons()

    by_step =
      for step <- steps,
          needs = of_step(step, workflow_id, reasons),
          needs != [],
          into: %{},
          do: {step.id, needs}

    %{"reasons" => keys(reasons), "starts" => starts(definition, by_step)}
  end

  defp starts(_definition, by_step) when by_step == %{}, do: %{}

  defp starts(definition, by_step) do
    for %{key: key} <- definition.triggers,
        needs = definition |> Ways.surely(key) |> Enum.flat_map(&Map.get(by_step, &1, [])),
        needs != [],
        into: %{},
        do: {key, needs |> Enum.uniq() |> Enum.sort()}
  end

  @doc """
  What a run of `workflow` from the start `key` cannot do without, from its live version. `workflow` holds
  `live_needs`, which the row's own query reads. A version published before there were needs, or before
  a reason was installed, is read and asked once, and keeps the answer.
  """
  @spec of_workflow(map(), String.t() | nil) :: [need()]
  def of_workflow(workflow, key), do: Map.get(starts_of(workflow), key || Trigger.main_key(), [])

  @doc """
  Everything `workflow` may wait for: what each of its starts needs and what its runs wait for already
  (`waits_for`). It reads only what the row holds (`live_needs`, `waits_for`), for the pages.
  """
  @spec all_of(map()) :: [need()]
  def all_of(%{live_needs: live, waits_for: waits_for}) do
    starts = if is_map(live), do: Map.get(live, "starts", %{}), else: %{}
    starts |> Map.values() |> Enum.concat([waits_for]) |> Enum.concat() |> Enum.uniq()
  end

  @doc "What each start of the live version of `workflow` needs, by its key (`of_workflow/2`)."
  @spec starts_of(map()) :: %{String.t() => [need()]}
  def starts_of(%{live_version_id: nil}), do: %{}

  def starts_of(%{live_version: %Version{needs: kept}} = workflow),
    do: starts_of(kept, workflow)

  def starts_of(%{live_needs: kept} = workflow), do: starts_of(kept, workflow)

  defp starts_of(kept, workflow) do
    keys = keys(reasons())

    case kept do
      %{"reasons" => ^keys, "starts" => starts} -> starts
      _never_or_other_reasons -> kept_again(workflow)
    end
  end

  defp kept_again(%{live_version_id: id, site_id: site_id}) do
    version =
      Version
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.select([:id, :site_id, :workflow_id, :definition])
      |> Ash.read_one!(tenant: site_id, authorize?: false)

    case Definition.builder(version.definition) do
      {:ok, definition} ->
        needs = of_version(definition, version.workflow_id)

        version
        |> Ash.Changeset.for_update(:keep_needs, %{needs: needs},
          tenant: site_id,
          context: @engine
        )
        |> Ash.update!()

        needs["starts"]

      # It starts nothing: `MishkaAutomation.Resources.Changes.StartRun` says why.
      {:error, _no_longer_builds} ->
        %{}
    end
  end

  ## What is missing

  @doc "Of `needs`, those `site_id` does not give now, each with how it stands. None for none, no query."
  @spec missing([need()], String.t()) :: missing()
  def missing([], _site_id), do: %{}

  def missing(needs, site_id) do
    for {reason, names} <- by_reason(needs),
        {name, state} <- missing_of(reason, names, site_id),
        into: %{},
        do: {need(reason, name), state}
  end

  # A reason that raises says nothing, so what needs it waits.
  defp missing_of(reason, names, site_id) do
    case asked(reason, :missing, [names, site_id], :raised) do
      %{} = missing -> missing
      _raised_or_not_a_map -> Map.new(names, &{&1, :unknown})
    end
  end

  # A need whose reason is not installed any more holds nothing.
  defp by_reason(needs) do
    names =
      needs |> Enum.uniq() |> Enum.map(&split/1) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for reason <- reasons(), names = names[Plugins.key(reason)], do: {reason, names}
  end

  defp split(need) do
    [key, name] = String.split(need, ":", parts: 2)
    {key, name}
  end

  defp reasons, do: Plugins.all(:wait_reasons)
  defp keys(reasons), do: reasons |> Enum.map(&Plugins.key/1) |> Enum.sort()

  # A plugin's own code, on the way of every start: what it raises is told, and `otherwise` stands.
  defp asked(module, call, arguments, otherwise) do
    apply(module, call, arguments)
  rescue
    error ->
      Logger.warning(
        "[mishka_automation] the reason to wait #{inspect(module)} raised in #{call}: " <>
          Raised.kinds({error, __STACKTRACE__})
      )

      otherwise
  end

  ## In words

  @doc "What is `missing` as part of a sentence, at most three things of it."
  @spec short(missing()) :: String.t()
  def short(missing) do
    missing
    |> Enum.sort()
    |> Enum.take(3)
    |> Enum.map_join(", ", fn {need, state} -> short(need, state) end)
  end

  defp short(need, state) do
    {key, name} = split(need)

    case state != :unknown and Plugins.fetch(:wait_reasons, key) do
      {:ok, reason} -> asked(reason, :short, [name, state], unknown(name))
      _raised_or_gone -> unknown(name)
    end
  end

  defp unknown(name),
    do:
      MishkaCmsCore.Localized.plain(
        "default",
        gettext_noop("it is not known whether \"{$name}\" is there"),
        name: name
      )

  @doc "Why a start waits, one sentence, as its signal and its run say it; with nothing missing any more, that its turn comes."
  @spec note(missing()) :: String.t()
  def note(missing) when missing == %{},
    do: gettext("What it waited for is back; this run waits its turn.")

  def note(missing),
    do:
      MishkaCmsCore.Localized.plain("default", gettext_noop("It waits: {$what}."),
        what: short(missing)
      )

  @doc "Why a step that waited its `hours` for what is `missing` did not run, one sentence."
  @spec late_reason(missing(), pos_integer()) :: String.t()
  def late_reason(missing, hours),
    do:
      MishkaCmsCore.Localized.plain(
        "default",
        gettext_noop("It waited {$hours} h and did not run: {$what}."),
        hours: hours,
        what: short(missing)
      )

  @doc "Why a start of a memory workflow, which waits for nothing, started nothing, one sentence."
  @spec refused_memory_note(missing()) :: String.t()
  def refused_memory_note(missing),
    do:
      MishkaCmsCore.Localized.plain("default", gettext_noop("It can't run now: {$what}."),
        what: short(missing)
      )

  @doc "Why a start whose caller waits for its answer started nothing, one sentence."
  @spec refused_note(missing()) :: String.t()
  def refused_note(missing),
    do:
      MishkaCmsCore.Localized.plain(
        "default",
        gettext_noop(
          "It can't run now: {$what}. Its caller waits for an answer, so it was told at once."
        ),
        what: short(missing)
      )

  @doc """
  The whole story of what is `missing` on `site_id` for `viewer`
  (`MishkaAutomation.WaitReason.Said`), in one order. The queries are the reasons' own.
  """
  @spec said(missing(), String.t(), map() | nil) :: [Said.t()]
  def said(missing, _site_id, _viewer) when missing == %{}, do: []

  def said(missing, site_id, viewer) do
    for {reason, names} <- missing |> Map.keys() |> by_reason(),
        held = for(name <- Enum.sort(names), do: {name, missing[need(reason, name)]}),
        told <- told(reason, held, %{site_id: site_id, viewer: viewer}),
        do: told
  end

  defp told(reason, held, asker) do
    {unknown, known} = Enum.split_with(held, &(elem(&1, 1) == :unknown))
    said = if known == [], do: [], else: asked(reason, :said, [known, asker], [])

    built = for map <- List.wrap(said), {:ok, told} <- [Said.builder(map)], do: told

    case length(built) == length(known) do
      true -> built ++ plainly(reason, unknown)
      false -> plainly(reason, held)
    end
  end

  # A reason that could not tell its story is still named.
  defp plainly(reason, held),
    do: for({name, state} <- held, do: %Said{what: short(need(reason, name), state)})

  ## Beginning to wait

  @doc "The workflow of `run`, as `begin/2` and `MishkaAutomation.Triggers.Waiting.limits/1` take it: one query."
  @spec workflow(map()) :: Workflow.t()
  def workflow(run) do
    Workflow
    |> Ash.Query.filter(id == ^run.workflow_id)
    |> Ash.Query.select([:id, :site_id, :waits_for, :starts_wait_most, :starts_wait_hours])
    |> Ash.read_one!(tenant: run.site_id, authorize?: false)
  end

  @doc """
  Something of `workflow` begins to wait for `missing`: the workflow keeps it (`waits_for`), so its owner
  is told once (`MishkaAutomation.Engine.Needs.Notice`), however many wait. Answers whether something of
  it is new, decided by one conditional update; no write when it is not.
  """
  @spec begin(map(), missing()) :: boolean()
  def begin(_workflow, missing) when missing == %{}, do: false

  def begin(%{waits_for: waits_for} = workflow, missing) do
    needs = Map.keys(missing)

    case needs -- waits_for do
      [] -> false
      new -> begun(workflow, needs, new)
    end
  end

  defp begun(workflow, needs, new) do
    %Ash.BulkResult{status: :success, records: marked} =
      Workflow
      |> Ash.Query.filter(id == ^workflow.id)
      |> Ash.bulk_update(:wait_for, %{needs: needs},
        tenant: workflow.site_id,
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_records?: true,
        return_errors?: true,
        notify?: true
      )

    marked != [] and new_wait(workflow, new)
  end

  defp new_wait(workflow, needs) do
    :telemetry.execute(@waiting, %{}, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      needs: needs
    })

    :ok = look_again()
    true
  end

  @doc """
  Something a reason may read changed: what waited for it goes on, by a job of its own, once the
  transaction it is called in commits.
  """
  @spec changed() :: :ok
  def changed do
    # Named, since a job with no argument counts as the same as the second look that waits.
    AshOban.schedule(Wait, :release_needing, action_arguments: %{again: false})
    :ok
  end

  @doc "A second look in a few seconds, by a job of its own, see the moduledoc."
  @spec look_again() :: :ok
  def look_again do
    %{"action_arguments" => %{"again" => true}}
    |> ReleaseNeeding.new(schedule_in: @again_seconds)
    |> Oban.insert!()

    :ok
  end

  @doc "Every installed reason that keeps something of the site on this node reads it again."
  @spec refresh(String.t()) :: :ok
  def refresh(site_id) do
    for reason <- reasons(), function_exported?(reason, :refresh, 1) do
      asked(reason, :refresh, [site_id], :ok)
    end

    :ok
  end
end
