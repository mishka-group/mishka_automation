# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FailureRule do
  @moduledoc """
  What one failed step or branch does to its group. The core's are `fail` (shown as "Stop") and
  `continue` ("Carry on") (`MishkaAutomation.FailureRules`); an extension adds its own on
  `"automation:failure_rules"` (`MishkaAutomation.Plugins`).

  In a together or for-each group the gate asks `on_failed/2` each time a branch fails, under its
  row lock: `:close` closes the gate as failed, `:open` hands the failure on. **Pure and fast**,
  as `MishkaAutomation.JoinRule`. In an in-order group there are no branches to count, so
  `chain/0` says what the rule means there: `:stop` (as `fail`) or `:skip` (as `continue`).
  """

  @doc "Its key, unique among failure rules."
  @callback key() :: String.t()
  @doc "The name a page shows."
  @callback label() :: String.t()
  @doc "One sentence on what it does."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil

  @doc "A branch failed: close the gate as failed, or keep it open."
  @callback on_failed(MishkaAutomation.JoinRule.counts(), options :: map()) :: :close | :open

  @doc "What the rule means in an in-order group."
  @callback chain() :: :stop | :skip
end
