# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram.Settings do
  @moduledoc "What an account on Telegram needs (`MishkaAutomation.Channels.Telegram`): the token of its bot."

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :token, String.t(), enforce: true, validator: {__MODULE__, :token}
  end

  @letters Enum.concat([?a..?z, ?A..?Z, ?0..?9, [?_, ?-]])

  @doc false
  def token(:token, value) when value in [nil, ""],
    do: {:error, :token, gettext("Paste the token first.")}

  def token(:token, value) when is_binary(value) do
    with [number, code] <- value |> String.trim() |> String.split(":"),
         {_number, ""} <- Integer.parse(number),
         true <- byte_size(code) in 20..100 and plain?(code) do
      {:ok, :token, number <> ":" <> code}
    else
      _another ->
        {:error, :token,
         gettext(
           "This does not look like a token of BotFather. It has a number, a colon and a long code."
         )}
    end
  end

  defp plain?(code), do: code |> to_charlist() |> Enum.all?(&(&1 in @letters))
end
