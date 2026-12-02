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
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun}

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
        %{
          id: id,
          actor: actor
        }
      ),
      do: {:ok, drawn(overlay, run, actor)}

  def overlay(_message, _overlay, _ctx), do: :ignore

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

    Map.merge(overlay, %{
      run: %{
        id: run.id,
        state: run.state,
        step: run.current_step_id,
        step_name: step_name(run, actor),
        waits_for: waits_for(run, step_runs)
      },
      steps: steps
    })
  end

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

  @doc "The words of the toolbar's button that hides and shows the run."
  @spec toggle_label(map()) :: String.t()
  def toggle_label(%{overlay: %{shown?: false}}), do: gettext("Show the latest run")
  def toggle_label(_state), do: gettext("Hide the latest run")
end
