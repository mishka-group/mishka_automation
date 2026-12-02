# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallback do
  @moduledoc """
  What happens when a failed group's tries are used up (its `retry.then`). The core's are
  `pipe` (the default: the group's "If it fails" pipe, else the run fails), `carry_on`, `fail`
  and `ask` (`MishkaAutomation.Fallbacks`); an extension adds its own on
  `"automation:fallbacks"` (`MishkaAutomation.Plugins`), for example "page the person on call,
  then wait for a reply": steps of its own step types and their edges.

  `compile/2` gets the group and where things are: `again` (the group's entry), `carry_on`
  (where the group's normal pipes go, or nil when it is the last), `error_pipe` (the "If it
  fails" pipe's target, or nil) and `name`. It answers the steps and edges it makes and the
  step a run enters it at. A fallback makes only steps of registered step types.
  """

  @typedoc "Where a group's fallback may lead."
  @type context :: %{
          again: String.t(),
          carry_on: String.t() | nil,
          error_pipe: String.t() | nil,
          name: String.t()
        }

  @doc "Its key, unique among fallbacks."
  @callback key() :: String.t()
  @doc "The name a page shows."
  @callback label() :: String.t()
  @doc "One sentence on what it does."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil

  @doc "The steps and edges of the fallback, and the step a run enters it at."
  @callback compile(group :: map(), context()) :: %{
              steps: [map()],
              edges: [map()],
              entry: String.t()
            }
end
