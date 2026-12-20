# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.System.BuiltInSystemTest do
  @moduledoc """
  The built-in memory system, Postgres, behind the same contract every store is held to
  (`MishkaAutomation.Test.KnowledgeSystemCase`, #243): Knowledge's search suite on its memories.
  """
  use MishkaAutomation.Test.KnowledgeSystemCase,
    module: MishkaAutomation.Knowledge.System.Postgres
end
