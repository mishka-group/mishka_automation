# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallbacks.Pipe do
  @moduledoc "The core fallback `pipe` (the default): the group's \"If it fails\" pipe; with none, the run fails with the group's error."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "pipe"
  @impl true
  def label, do: gettext("Take the If-it-fails pipe")
  @impl true
  def summary, do: gettext("Goes on along the group's failure pipe; with none, the run fails.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(_group, %{error_pipe: to}) when is_binary(to),
    do: %{steps: [], edges: [], entry: to}

  def compile(group, context), do: Parts.stop(group, context)
end

defmodule MishkaAutomation.Fallbacks.CarryOn do
  @moduledoc "The core fallback `carry_on`: goes on along the group's normal pipes, handing the failure on."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "carry_on"
  @impl true
  def label, do: gettext("Carry on")
  @impl true
  def summary, do: gettext("Goes on as if the group had ended, handing its failure on.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(_group, %{carry_on: to}) when is_binary(to), do: %{steps: [], edges: [], entry: to}

  def compile(group, _context) do
    done =
      Parts.made_step(group, "done", "caught", gettext("%{group}: carry on", group: group.name))

    %{steps: [done], edges: [], entry: done.id}
  end
end

defmodule MishkaAutomation.Fallbacks.Fail do
  @moduledoc "The core fallback `fail`: the run fails now, even when an \"If it fails\" pipe exists."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "fail"
  @impl true
  def label, do: gettext("Stop the run")
  @impl true
  def summary, do: gettext("The run fails with the group's error.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(group, context), do: Parts.stop(group, context)
end

defmodule MishkaAutomation.Fallbacks.Ask do
  @moduledoc """
  The core fallback `ask`: a card for a person (`MishkaAutomation.StepTypes.Recover`): **Try
  again**, **Carry on**, or **Stop the run**. By default the publishers of the workflow's project
  answer it, and it expires after 72 hours, which fails the run (owner, 2026-12-01). "Try again"
  is a loop back to the group's entry capped at the app's loop ceiling, so a person cannot loop
  for ever either; past it the run fails.
  """
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Defaults
  alias MishkaAutomation.Workflow.Parts

  @answered_by ["role:publisher"]
  @timeout_hours 72

  @impl true
  def key, do: "ask"
  @impl true
  def label, do: gettext("Ask a person")
  @impl true
  def summary, do: gettext("A person chooses: try again, carry on, or stop the run.")
  @impl true
  def settings, do: nil

  @impl true
  def compile(group, context) do
    %{loops: %{max: max}, ceilings: %{loops: hard}} = Defaults.get()
    stop = Parts.stop(group, context)
    carry = MishkaAutomation.Fallbacks.CarryOn.compile(group, context)

    ask =
      group
      |> Parts.made_step("ask", "recover", gettext("%{group}: ask a person", group: group.name))
      |> Map.merge(%{
        settings: %{
          "prompt" =>
            gettext("Group %{group} failed. Try it again, carry on, or stop the run?",
              group: group.name
            ),
          "answered_by" => @answered_by,
          "timeout_hours" => @timeout_hours
        },
        retry: %{"max_attempts" => 1}
      })

    edges = [
      Parts.edge(ask.id, context.again, "again",
        group: group.key,
        max_visits: min(max, hard),
        exhausted_to: stop.entry
      ),
      Parts.edge(ask.id, carry.entry, "carry_on", group: group.key)
    ]

    %{
      steps: [ask | stop.steps ++ carry.steps],
      edges: edges ++ stop.edges ++ carry.edges,
      entry: ask.id
    }
  end
end
