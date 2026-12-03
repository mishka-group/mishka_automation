# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Live do
  @moduledoc """
  The latest run drawn over the workflow builder's canvas (#33, "Something running"; #76): a dot
  on each step (green done, indigo running, amber waiting for a person, red failed, grey not
  reached), the live link and the run log line.

  The builder follows the topics `topics/1` names, the runs of the workflow's site as
  `MishkaAutomation.Run` broadcasts them, and hands each message to `overlay/3`
  (`MishkaCmsCore.Builder.Kind.Document`, through `MishkaAutomationWeb.Builder.Document`): a run of
  this workflow that moved is read again with its step runs (two reads), and the overlay is
  `%{run: %{id, state, step, step_name}, steps: %{step_id => state}}`, the trigger done once a run
  started. A run of another workflow
  is ignored. The first message, `:opened`, reads the newest run.

  The toolbar's "Hide the latest run" flips the overlay's `shown?` (the builder's
  `:toggle_overlay`); `toggle_label/1` and `link_label/1` are the words of its two buttons.

  ## The Preview's run

  The builder's Preview (`MishkaAutomationWeb.Builder.Preview`) follows one run's topics as well:
  a step run of the run drawn (`automation:step_run:<run_id>`) reads it again, so a step's dot
  turns running as it starts. Every drawn run also carries what the Preview bar shows:

    * `:line`: "Sandbox run #12 · running "Fetch"", then the end sentence ("It finished well in
      4 s", "It failed at "Fetch": …", "It was stopped");
    * `:link`: `{"Open the run", path}`;
    * `:walked`: `%{edge_id => true}` for the pipes the run went along, a pipe whose two groups
      both ran a step, for a run that keeps the draft it ran (the canvas draws the others dulled);
      `nil` for a run pinned to a version, so no pipe is dulled.

  A sandbox run the reader started that fails chooses its failed step on the canvas once, so the
  rail opens on it with its log.

  ## The tables of the History sheet

  The builder hands this module every message its page hears that the builder does not know. A
  broadcast that one of the sheet's Gervaz tables follows (`MishkaAutomation.WorkflowDraft`'s, a
  new version) goes on to that table (`MishkaGervaz.Table.Realtime.forward/1`), so a second tab
  sees a named draft saved in the first without a reload.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.DocumentSession

  @doc "The run topics of the editor's site: every site's for a master."
  @spec topics(map()) :: [String.t()]
  def topics(%{site_id: site_id}), do: MishkaAutomation.Topics.runs(site_id)

  @doc "The overlay after `message`, or `:ignore`."
  @spec overlay(term(), map(), map()) :: {:ok, map()} | :ignore
  def overlay(:opened, overlay, %{id: id, actor: actor}) do
    Run
    |> Ash.Query.filter(workflow_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read(actor: actor, tenant: site(actor, id))
    |> case do
      {:ok, [run]} -> {:ok, drawn(overlay, run, actor)}
      _none -> {:ok, Map.merge(overlay, %{run: nil, steps: %{}})}
    end
  end

  def overlay(
        %Phoenix.Socket.Broadcast{payload: %{data: %Run{workflow_id: id} = run}},
        overlay,
        %{id: id, actor: actor} = ctx
      ),
      do: {:ok, overlay |> drawn(run, actor) |> chose_failed(run, ctx)}

  def overlay(
        %Phoenix.Socket.Broadcast{payload: %{data: %StepRun{run_id: run_id} = step_run}},
        %{run: %{id: run_id}} = overlay,
        %{actor: actor} = ctx
      ) do
    case Ash.get(Run, run_id, actor: actor, tenant: step_run.site_id) do
      {:ok, run} -> {:ok, overlay |> drawn(run, actor) |> chose_failed(run, ctx)}
      {:error, _gone} -> :ignore
    end
  end

  def overlay(message, _overlay, _ctx) do
    MishkaGervaz.Table.Realtime.forward(message)
    :ignore
  end

  # A master reads runs of the workflow's site; a site user of their own.
  defp site(%{site_id: nil}, id) do
    case Ash.get(MishkaAutomation.Workflow, id, action: :read_any, authorize?: false) do
      {:ok, workflow} -> workflow.site_id
      _gone -> nil
    end
  end

  defp site(%{site_id: site_id}, _id), do: site_id

  defp drawn(overlay, run, actor) do
    step_runs =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(actor: actor, tenant: run.site_id)

    steps =
      step_runs
      |> Map.new(&{&1.step_id, state(&1.state)})
      |> Map.put(MishkaAutomationWeb.Builder.TriggerPart.id(), :done)

    drawn_run = %{
      id: run.id,
      number: run.number,
      sandbox: run.sandbox,
      started_by_id: run.started_by_id,
      state: run.state,
      step: run.current_step_id,
      step_name: step_name(run, actor),
      waits_for: waits_for(run, step_runs),
      error: run.error,
      seconds: seconds(run)
    }

    Map.merge(overlay, %{
      run: drawn_run,
      steps: steps,
      line: line(drawn_run),
      link: {gettext("Open the run"), MishkaAutomationWeb.Routes.run_path(run.id)},
      walked: walked(run, steps)
    })
  end

  defp seconds(%{finished_at: %DateTime{} = finished, inserted_at: %DateTime{} = started}),
    do: max(DateTime.diff(finished, started), 0)

  defp seconds(_run), do: nil

  # The pipes a run that keeps its draft went along: both ends ran a step. A run pinned to a
  # version keeps no draft of its own, and draws none.
  defp walked(%{definition: %{} = stored}, steps) do
    case Definition.builder(stored) do
      {:ok, definition} ->
        graph = definition |> Draft.of() |> Document.to_graph()

        ran =
          for node <- graph.nodes,
              Map.get(steps, node.id) in [:done, :running, :waiting, :failed],
              into: MapSet.new(),
              do: node.container

        for edge <- graph.edges,
            MapSet.member?(ran, edge.from) and MapSet.member?(ran, edge.to),
            into: %{},
            do: {edge.id, true}

      {:error, _errors} ->
        nil
    end
  end

  defp walked(_run, _steps), do: nil

  # A sandbox run the reader started that failed chooses its failed step, once.
  defp chose_failed(
         %{run: %{state: :failed, sandbox: true, step: step, id: id}} = overlay,
         %{started_by_id: by},
         %{actor: %{id: by}, token: token}
       )
       when is_binary(step) and is_binary(token) do
    case overlay[:chosen] do
      ^id ->
        overlay

      _not_yet ->
        DocumentSession.select(token, {:node, step}, :canvas)
        Map.put(overlay, :chosen, id)
    end
  end

  defp chose_failed(overlay, _run, _ctx), do: overlay

  @doc """
  The Preview bar's line for a drawn run (`overlay.run`): what it is doing now, then how it ended.
  """
  @spec line(map() | nil) :: String.t() | nil
  def line(nil), do: nil

  def line(%{state: :succeeded, seconds: seconds}) when is_integer(seconds),
    do: gettext("It finished well in %{n} s", n: seconds)

  def line(%{state: :succeeded}), do: gettext("It finished well")

  def line(%{state: :failed, step_name: step, error: error}) when is_binary(error),
    do: gettext(~s(It failed at "%{step}": %{error}), step: step, error: error)

  def line(%{state: :failed, step_name: step}),
    do: gettext(~s(It failed at "%{step}"), step: step)

  def line(%{state: :cancelled}), do: gettext("It was stopped")

  def line(%{state: :waiting, waits_for: :person, step_name: step} = run),
    do: gettext(~s(%{run} · waits for an answer at "%{step}"), run: run_name(run), step: step)

  def line(%{state: :waiting, step_name: step} = run),
    do: gettext(~s(%{run} · waits at "%{step}"), run: run_name(run), step: step)

  def line(%{step_name: nil} = run), do: gettext("%{run} · starting", run: run_name(run))

  def line(%{step_name: step} = run),
    do: gettext(~s(%{run} · running "%{step}"), run: run_name(run), step: step)

  defp run_name(%{sandbox: true, number: n}), do: gettext("Sandbox run #%{n}", n: n)
  defp run_name(%{number: n}), do: gettext("Run #%{n}", n: n)

  # A waiting run waits for a person only when the step it waits at asks one (a step of the
  # `:human` kind); a delay, a retry's pause or a group's join waits for its time.
  defp waits_for(%{state: :waiting, current_step_id: id}, step_runs) do
    step_runs
    |> Enum.filter(&(&1.step_id == id and &1.state == :waiting))
    |> List.last()
    |> waits_for()
  end

  defp waits_for(_run, _step_runs), do: nil

  defp waits_for(%{type: type}) do
    case MishkaAutomation.StepTypes.fetch(type) do
      {:ok, module} -> if module.__step_type__().kind == :human, do: :person, else: :time
      :error -> :time
    end
  end

  defp waits_for(nil), do: :time

  defp state(:succeeded), do: :done
  defp state(:running), do: :running
  defp state(:waiting), do: :waiting
  defp state(:failed), do: :failed
  defp state(_other), do: :not_reached

  defp step_name(%{current_step_id: nil}, _actor), do: nil

  defp step_name(%{current_step_id: id, definition: %{"steps" => steps}}, _actor)
       when is_list(steps) do
    Enum.find_value(steps, id, &(&1["id"] == id && &1["name"]))
  end

  # A run pinned to a version keeps no definition of its own: the name comes from the version's.
  defp step_name(%{current_step_id: id} = run, actor) do
    case Ash.load(run, :current_step_name, actor: actor, tenant: run.site_id) do
      {:ok, %{current_step_name: name}} when is_binary(name) -> name
      _unnamed -> id
    end
  end

  @doc "The words of the live link: what the latest run is doing now."
  @spec link_label(map()) :: String.t()
  def link_label(%{overlay: %{run: %{state: state, step_name: step} = run}}) do
    case {state, Map.get(run, :waits_for)} do
      {state, _for} when state in [:queued, :running] ->
        gettext(~s(Live: running "%{step}"), step: step)

      {:waiting, :person} ->
        gettext(~s(Live: waits for a person at "%{step}"), step: step)

      {:waiting, _time} ->
        gettext(~s(Live: waits at "%{step}" until its time comes), step: step)

      {state, _for} ->
        finished_label(state, step)
    end
  end

  def link_label(_state), do: gettext("No run yet · try it in the sandbox to see one here")

  defp finished_label(state, step) do
    case state do
      :failed -> gettext(~s(The latest run failed at "%{step}"), step: step)
      :succeeded -> gettext("The latest run finished well")
      _stopped -> gettext("The latest run was stopped")
    end
  end

  @doc """
  The words of the top bar's Level link: the workflow's autonomy level as it opened
  (`MishkaAutomationWeb.Builder.Document`'s `meta`), "Level 2 · asks before outside actions".
  """
  @spec level_label(map()) :: String.t()
  def level_label(%{session: %{meta: %{level: level}}}) when is_integer(level),
    do: gettext("Level %{n} · %{what}", n: level, what: level_words(level))

  def level_label(_state), do: gettext("Level")

  defp level_words(1), do: gettext("asks every time")
  defp level_words(4), do: gettext("runs alone")
  defp level_words(_level), do: gettext("asks before outside actions")

  @doc "The words of the toolbar's button that hides and shows the run."
  @spec toggle_label(map()) :: String.t()
  def toggle_label(%{overlay: %{shown?: false}}), do: gettext("Show the latest run")
  def toggle_label(_state), do: gettext("Hide the latest run")
end
