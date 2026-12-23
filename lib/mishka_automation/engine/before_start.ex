# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.BeforeStart do
  @moduledoc """
  The checks before a run starts (#15), asked by `MishkaAutomation.Run :start`
  (`MishkaAutomation.Resources.Changes.StartRun`) once it has read the workflow. A refused start
  writes nothing and answers the sentence on `workflow_id`.

  In order:

    1. **Permission**: the `:start` action's own policy (a runner of the project, a master).
    2. **Site switch**: Automation is switched off on the site (`MishkaAutomation.Settings.Switch`):
       "Automation is switched off on this site." `MishkaAutomation.Run`'s own validation
       (`Validations.SiteOn`) refuses every create on such a site too; this check answers first
       for a caller that asks before it creates (a trigger).
    3. **Level**: the run copies the workflow's level (`level_at_start`); no level refuses a start
       today.
    4. **Plugins**, on the mishka_installer event `"automation:run:before_start"`, in priority
       order, with `%{workflow:, site_id:, actor:, sandbox:, started_by_kind:, input:, refuse: nil}`;
       a plugin refuses with a sentence in `refuse` (and `{:reply, :halt, data}`). A budget check
       is such a plugin. One that raises refuses with a plain sentence. A plugin whose package
       the site switched off on the Settings page is skipped there
       (`MishkaAutomation.Engine.Hooks.call/3`).

  Once the version it will run is read, `rights/3` asks two things more, both of the person it runs
  as:

    5. **What the workflow asks**: the one more CMS permission set on it ("Who starts it also needs",
       `MishkaAutomation.Workflow.StarterPermission`). A sandbox run is asked it only when a step
       of it is set to run for real.
    6. **Rights**: a "Use a CMS tool" step the run will surely reach
       (`MishkaAutomation.Workflow.Ways`) calls a tool the person it runs as may not use: "The person
       this runs as may not create a blog post." (`MishkaAutomation.Tools.Rights`, #318). So the run
       ends before a model is paid or a person is asked for nothing. A step on a branch refuses no
       start, since the run may never reach it; the Audit warns about both. A sandbox run calls no
       tool, so it is never refused for one. The server log gets one warning.

  ## Telemetry

  `[:mishka_cms, :automation_run, :refused]` when a start is refused, with `:site_id`,
  `:workflow_id` and `:check` (`:site_switch`, `:plugin`, `:permission` or `:rights`).

  How many runs of a workflow go at once is not a check here: a run over `max_parallel_runs` is
  held, not refused (`MishkaAutomation.Resources.Actions.Fire`,
  `MishkaAutomation.Resources.Changes.StartRun`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Tools.{Rights, Use}
  alias MishkaAutomation.Workflow.{Definition, StarterPermission, Ways}

  @event MishkaAutomation.Events.run_before_start()

  @doc "The event a plugin refuses a start on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "Whether `workflow` may start a run now; the sentence that says why not otherwise."
  @spec check(map(), map()) :: :ok | {:error, String.t()}
  def check(workflow, start) do
    with :ok <- site_switch(workflow), do: plugins(workflow, start)
  end

  @doc """
  Whether the person `start` runs as (its `:actor`) holds what the workflow asks of whoever starts
  it, and has the right to every tool its run of `definition` from `start`'s `:start_key` will
  surely call, see the moduledoc; the sentences that say which not otherwise, at most three. `:who`
  is `:you` when that person starts it themselves, else `:runs_as`.
  """
  @spec rights(map(), Definition.t(), map()) :: :ok | {:error, String.t()}
  def rights(workflow, definition, start) do
    with :ok <- permission(workflow, definition, start), do: tools(workflow, definition, start)
  end

  defp permission(workflow, definition, %{actor: actor, sandbox: sandbox} = start) do
    with true <- not sandbox or Enum.any?(definition.steps, &for_real?/1),
         "" <> sentence <- StarterPermission.refusal(workflow, actor, start[:who] || :you) do
      refused(workflow, :permission, sentence)
    else
      _may -> :ok
    end
  end

  defp for_real?(%{sandbox: %{mode: "run"}}), do: true
  defp for_real?(_step), do: false

  defp tools(_workflow, _definition, %{sandbox: true}), do: :ok

  defp tools(workflow, definition, %{actor: actor, start_key: key}) do
    with [_one | _more] = calls <- Enum.filter(definition.steps, &Use.tool_of/1),
         sure = Ways.surely(definition, key),
         [_first | _rest] = names <-
           for(step <- calls, step.id in sure, do: Use.tool_of(step)),
         lacking when lacking != %{} <- Rights.lacking(names, actor, workflow.site_id) do
      tools = names |> Enum.uniq() |> Enum.filter(&is_map_key(lacking, &1))

      Logger.warning(
        "[mishka_automation] workflow #{workflow.id} started nothing: the person it runs as may not use " <>
          Enum.join(tools, ", ")
      )

      refused(workflow, :rights, tools |> Enum.take(3) |> Enum.map_join(" ", &lacking[&1]))
    else
      _every_right -> :ok
    end
  end

  defp site_switch(workflow) do
    case MishkaAutomation.Settings.Switch.on?(workflow.site_id) do
      true ->
        :ok

      false ->
        refused(workflow, :site_switch, gettext("Automation is switched off on this site."))
    end
  end

  defp plugins(workflow, start) do
    data = Map.merge(start, %{workflow: workflow, site_id: workflow.site_id, refuse: nil})

    case MishkaAutomation.Engine.Hooks.call(@event, data, workflow.site_id) do
      %{refuse: refuse} when is_binary(refuse) and refuse != "" ->
        refused(workflow, :plugin, refuse)

      {:raised, _plugin} ->
        refused(workflow, :plugin, gettext("A plugin refused this run before it started."))

      _go ->
        :ok
    end
  end

  defp refused(workflow, check, sentence) do
    :telemetry.execute([:mishka_cms, :automation_run, :refused], %{}, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      check: check
    })

    {:error, sentence}
  end
end
