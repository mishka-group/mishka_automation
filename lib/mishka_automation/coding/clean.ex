# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Clean do
  @moduledoc "Takes the keys and passwords out of what an agent wrote or a stranger's program printed, before it is kept."

  alias MishkaAutomation.Engine.Lines
  alias MishkaCmsCore.Agent.SecretShapes

  @doc """
  `text` with each secret hidden.

      iex> MishkaAutomation.Coding.Clean.text("password: hunter2-hunter2")
      "password: [hidden]"
  """
  @spec text(String.t()) :: String.t()
  def text(text) do
    Regex.replace(~r/[^\s"'`,;()<>\[\]]{12,}/u, Lines.received_text(text), fn word ->
      if SecretShapes.secret_shaped?(word), do: "[hidden]", else: word
    end)
  end
end
