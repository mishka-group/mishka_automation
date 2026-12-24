# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Pack.Elixir do
  @moduledoc """
  The pack "Elixir" (`elixir`): its checks are the coding checks that name it
  (`MishkaAutomation.Coding.Check`), so they run on the site's server runner.
  """

  use MishkaAutomation.Evals.Pack,
    key: "elixir",
    label: "Elixir",
    summary: "What a change of Elixir code needs before a person reads it.",
    icon: "code"
end
