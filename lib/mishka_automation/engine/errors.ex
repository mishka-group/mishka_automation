# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Errors do
  @moduledoc """
  The short sentence a run shows for an error the engine's job ended with; the whole error goes
  to the log by Oban.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "A short sentence for `error`."
  @spec message(term()) :: String.t()
  def message(%{message: message}) when is_binary(message), do: message
  def message(message) when is_binary(message), do: message
  def message(nil), do: gettext("The run stopped for a reason the engine could not tell.")
  def message(error) when is_exception(error), do: Exception.message(error)
  def message(_error), do: gettext("The run stopped for a reason the engine could not tell.")
end
