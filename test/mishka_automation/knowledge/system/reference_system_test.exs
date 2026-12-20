# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.System.ReferenceSystemTest do
  @moduledoc """
  A store that is not Postgres (`MishkaAutomation.Test.KnowledgeReferenceSystem`, in this node's
  memory) passes the same search suite as the built-in one (#243, "Done when"): two sites and two
  scopes never mix, a forgotten piece is not found, and the filter runs before the limit.
  """
  use MishkaAutomation.Test.KnowledgeSystemCase,
    module: MishkaAutomation.Test.KnowledgeReferenceSystem
end
