# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Gateway.Wire do
  @moduledoc """
  The wire under a kept connection (`MishkaAutomation.Channels.Discord.Gateway`): it opens, sends a text, reads
  what comes to the process that opened it, and closes. It knows no word of Discord's.

  `MishkaAutomation.Channels.Discord.Gateway.Wire.Mint` is the real one. The practice chat plays Discord's side
  in this node (`MishkaAutomation.Channels.Practice.Discord.Gateway`).
  """

  @typedoc "An open wire, as its own module keeps it."
  @type t :: term()

  @typedoc "What came: a text, or the other side's goodbye with its number."
  @type frame :: {:text, String.t()} | {:closed, non_neg_integer() | nil}

  @doc "Whether `url` leads to who it should. No other address is opened."
  @callback trusted?(url :: term()) :: boolean()

  @doc "Opens `url`. What comes over it arrives as messages of the calling process."
  @callback open(url :: String.t()) :: {:ok, t()} | {:error, term()}

  @doc "Sends one text."
  @callback write(t(), text :: String.t()) :: {:ok, t()} | {:error, term()}

  @doc """
  Reads a message of the process: what it brought, `:unknown` when it is not of this wire. `{:error, :too_big}` is
  a text over the limit, and any other error a wire that broke.
  """
  @callback heard(t(), message :: term()) :: {:ok, t(), [frame()]} | {:error, term()} | :unknown

  @doc "Closes the wire with `code`."
  @callback close(t(), code :: pos_integer()) :: :ok
end
