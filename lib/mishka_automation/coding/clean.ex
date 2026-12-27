# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Clean do
  @moduledoc "Takes the keys and passwords out of what an agent wrote or a stranger's program printed, before it is kept."

  alias MishkaAutomation.Engine.Lines
  alias MishkaCmsCore.Agent.SecretShapes

  @doc """
  `data` without the values under a name that reads like a secret, and with every text of it as `text/1`
  leaves it.

      iex> MishkaAutomation.Coding.Clean.data(%{"password" => "x", "list" => ["token=abc"]})
      %{"password" => "[hidden]", "list" => ["token=[hidden]"]}
  """
  @spec data(term()) :: term()
  def data(data), do: data |> Lines.received() |> texts()

  defp texts(%{} = data) when not is_struct(data),
    do: Map.new(data, fn {name, value} -> {name, texts(value)} end)

  defp texts(data) when is_list(data), do: Enum.map(data, &texts/1)
  defp texts(data) when is_binary(data), do: text(data)
  defp texts(data), do: data

  @doc """
  `text` with each secret hidden.

      iex> MishkaAutomation.Coding.Clean.text("password: hunter2-hunter2")
      "password: [hidden]"

  The address an agent hands its commits in at is for that agent alone, so its last part is hidden too.

      iex> MishkaAutomation.Coding.Clean.text("curl https://a.test/submits/3kF9vQ2mXw8LzT5nYb7RcD1sHj6PgA0e")
      "curl https://a.test/submits/[hidden]"

  So it is when the line was cut in the middle of it:

      iex> MishkaAutomation.Coding.Clean.text("curl https://a.test/submits/3kF9")
      "curl https://a.test/submits/[hidden]"
  """
  @spec text(String.t()) :: String.t()
  def text(text) do
    ~r/[^\s"'`,;()<>\[\]]{12,}/u
    |> Regex.replace(Lines.received_text(text), fn word ->
      if SecretShapes.secret_shaped?(word), do: "[hidden]", else: word
    end)
    |> String.replace(~r"(?<=/submits/)[A-Za-z0-9_-]+", "[hidden]")
  end
end
