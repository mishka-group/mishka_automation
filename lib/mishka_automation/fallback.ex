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

      defmodule MyExtension.Fallback.PageOnCall do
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

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "Where a group's fallback may lead."
  @type context :: %{
          again: String.t(),
          carry_on: String.t() | nil,
          error_pipe: String.t() | nil,
          name: String.t()
        }

  guardedstruct do
    callback :compile,
             [group :: map(), context :: context()],
             %{steps: [map()], edges: [map()], entry: String.t()},
             doc: "The steps and edges of the fallback, and the step a run enters it at."
  end
end
