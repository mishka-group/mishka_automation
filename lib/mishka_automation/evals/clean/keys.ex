# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean.Keys do
  @moduledoc """
  Writes `[key]` where a secret stood in a text an eval example is made of (#331): the shapes the hub
  refuses to keep (`MishkaCmsCore.Agent.SecretShapes`), a `Bearer` value and a JSON Web Token.
  """

  use MishkaAutomation.Evals.Cleaner,
    key: "eval.keys",
    label: "Keys and tokens",
    summary: "Writes [key] where a secret stood."

  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  @impl true
  def clean(text, _context), do: {:ok, PrivateShapes.without_keys(text)}
end
