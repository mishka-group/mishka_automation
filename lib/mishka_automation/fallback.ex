# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback do
  @moduledoc """
  What happens when a failed group's tries are used up (its `retry.then`). The core's are
  `pipe` (the default: the group's "If it fails" pipe, else the run fails), `carry_on`, `fail`
  and `ask`; an extension adds its own on `"automation:fallbacks"` (`MishkaAutomation.Plugins`),
  for example "page the person on call, then wait for a reply": steps of its own step types and
  their edges.

      defmodule MyExtension.Fallbacks.PageOnCall do
        use MishkaAutomation.Fallback,
          key: "my_extension.page_on_call",
          label: "Page the person on call",
          summary: "Pages the person on call and waits for a reply."

        @impl true
        def compile(group, context), do: MyExtension.page_steps(group, context)
      end

  The values are checked when the fallback compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  `compile/2` gets the group and where things are: `again` (the group's entry), `carry_on`
  (where the group's normal pipes go, or nil when it is the last), `error_pipe` (the "If it
  fails" pipe's target, or nil) and `name`. It answers the steps and edges it makes and the
  step a run enters it at. A fallback makes only steps of registered step types.
  """

  use GuardedStruct

  @typedoc "Where a group's fallback may lead."
  @type context :: %{
          again: String.t(),
          carry_on: String.t() | nil,
          error_pipe: String.t() | nil,
          name: String.t()
        }

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Its key, unique among fallbacks."

    field :label, String.t(), enforce: true, translate: true, doc: "The name a page shows."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what it does."

    field :settings, module(), doc: "The guarded_struct module of its own options, or nil."

    callback :compile,
             [group :: map(), context :: context()],
             %{steps: [map()], edges: [map()], entry: String.t()},
             doc: "The steps and edges of the fallback, and the step a run enters it at."
  end
end

defmodule MishkaAutomation.Fallbacks.Pipe do
  @moduledoc "The core fallback `pipe` (the default): the group's \"If it fails\" pipe; with none, the run fails with the group's error."
  use MishkaAutomation.Fallback,
    key: "pipe",
    label: "Take the If-it-fails pipe",
    summary: "Goes on along the group's failure pipe; with none, the run fails."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(_group, %{error_pipe: to}) when is_binary(to),
    do: %{steps: [], edges: [], entry: to}

  def compile(group, context), do: Parts.stop(group, context)
end

defmodule MishkaAutomation.Fallbacks.CarryOn do
  @moduledoc "The core fallback `carry_on`: goes on along the group's normal pipes, handing the failure on."
  use MishkaAutomation.Fallback,
    key: "carry_on",
    label: "Carry on",
    summary: "Goes on as if the group had ended, handing its failure on."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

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
  use MishkaAutomation.Fallback,
    key: "fail",
    label: "Stop the run",
    summary: "The run fails with the group's error."

  alias MishkaAutomation.Workflow.Parts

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
  use MishkaAutomation.Fallback,
    key: "ask",
    label: "Ask a person",
    summary: "A person chooses: try again, carry on, or stop the run."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Defaults
  alias MishkaAutomation.Workflow.Parts

  @answered_by ["role:publisher"]
  @timeout_hours 72

  @impl true
  def compile(group, context) do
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
        max_visits: Defaults.loop_ceiling(),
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
