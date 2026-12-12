# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.HubToolsContractTest do
  @moduledoc "The suite's own `\"hub:tools\"` plugin keeps the contract a developer's would (#171)."
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Test.Hooks.HubTools

  setup do
    MishkaCmsCore.Test.Installer.register!(
      MishkaAutomation.Test.Hooks.HubOperations,
      MishkaCmsCore.Agent.Operation.event()
    )

    :ok
  end
end
