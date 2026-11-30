# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.DataCase do
  @moduledoc """
  Test case for anything that touches the database but not the web layer: the core's
  `MishkaCmsCore.DataCase` (each test in its own sandboxed connection, rolled back at the end) with
  its sites and users (`MishkaCmsCore.Test.Factory`).
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      import MishkaCmsCore.DataCase
      import MishkaCmsCore.Test.Factory
    end
  end

  setup tags do
    MishkaCmsCore.DataCase.setup_sandbox(tags)
    :ok
  end
end
