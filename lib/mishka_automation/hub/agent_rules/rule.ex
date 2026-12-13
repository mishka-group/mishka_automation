# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRules.Rule do
  @moduledoc """
  One `rule` of `MishkaAutomation.Hub.AgentRules`: its `actions`, its `cap` (`:ask`, `:person` or
  `:never`) and its `line`. A Spark entity's target is a plain struct, which Spark builds and
  checks against the entity's schema.
  """

  defstruct [:actions, :cap, :line, :__spark_metadata__]

  @type t :: %__MODULE__{
          actions: [atom()],
          cap: :ask | :person | :never,
          line: String.t() | nil,
          __spark_metadata__: term()
        }
end
