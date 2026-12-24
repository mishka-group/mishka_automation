# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StepInspector do
  @moduledoc """
  The part of the Step tab a step type draws itself (`c:MishkaAutomation.StepType.inspector/0`), for
  a type whose Setup is more than one form, such as an AI step's Prompt, Tools and Skills.

  It is a `Phoenix.LiveComponent` that answers `chips/1`: its chips stand before the rail's own
  (Checks, Guard, Logs, Sandbox), and its `"setup"` chip takes the place of the rail's Setup. A chip of its
  own may not take the key of one of the rail's. The rail (`MishkaAutomationWeb.Builder.StepRail`)
  mounts it once for the chosen step, whatever chip is open, and hands it:

    * `chip`: the key of the open chip; it draws nothing for one it does not own;
    * `step` and `session`: the step of the open document and the editor's session;
    * `kept`: `%{setup: defaults, round: n, mark: mark}`, what a typed form opens with
      (`MishkaAutomation.Builder.Typed.setup_defaults/2` with the session's token, the person and the
      site) and how often the step was changed outside its forms, for
      `MishkaAutomationWeb.Builder.StepRail.form_id/4`;
    * `info`, `level`, `uses`, `gives` and `values`: the type, the workflow's level, what the step
      reads and hands on, and the values a chip of the setup offers;
    * `rail`: the rail's DOM id, for the `open` event (`value_pick`) and `chip`.

  Its forms save as you type through `MishkaAutomation.Builder.SetupForm`.
  """

  @doc "The chips of `step` (`%{type:, data:}`), `{key, label}`, in order."
  @callback chips(step :: map()) :: [{String.t(), String.t()}]
end
