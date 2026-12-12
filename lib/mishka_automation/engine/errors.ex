# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Errors do
  @moduledoc """
  The short sentence a run shows for an error the engine's job ended with; the whole error goes
  to the log by Oban.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc """
  A short sentence for `error`. An error of the engine's own code (an Ash `:unknown` error, a raw
  exception) is never shown as it is: the run says the engine stopped on its own error, and the
  log keeps the details. An invalid input says the sentences of its errors.
  """
  @spec message(term()) :: String.t()
  def message(%{class: :unknown}), do: own()

  def message(%{class: _class, errors: [_ | _] = errors}),
    do: Enum.map_join(errors, " ", &inner/1)

  def message(%{message: message}) when is_binary(message), do: message
  def message(message) when is_binary(message), do: message
  def message(nil), do: gettext("The run stopped for a reason the engine could not tell.")
  def message(error) when is_exception(error), do: own()
  def message(_error), do: gettext("The run stopped for a reason the engine could not tell.")

  @doc """
  `text` (a run's stored error) as a person reads it: a sentence as it is, an error the engine
  stored before it said its own errors in words (Ash's "Bread Crumbs", a raw "** (KeyError)") as
  the engine's own error.
  """
  @spec readable(String.t() | nil) :: String.t() | nil
  def readable(nil), do: nil

  def readable(text) when is_binary(text) do
    case String.contains?(text, ["Bread Crumbs", "** ("]) do
      true -> own()
      false -> text
    end
  end

  defp inner(%{message: message}) when is_binary(message), do: message
  defp inner(_error), do: own()

  defp own,
    do: gettext("The engine stopped on an error of its own. The server log has the details.")
end
