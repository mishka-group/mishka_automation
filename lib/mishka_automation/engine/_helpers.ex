# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Helpers do
  @moduledoc """
  Small pure functions the engine's modules share (`MishkaAutomation.Engine.Walk`,
  `MishkaAutomation.Engine.Chunks`, `MishkaAutomation.Engine.Lines`), so a run's error, its log
  lines and its cards say a step the same way.
  """

  @doc """
  What a sentence about a step calls it: the name the builder gave it, or its key when it has
  none, as the run page does.

      iex> MishkaAutomation.Engine.Helpers.step_name(%{"id" => "tool_send", "name" => "Send the mail"})
      "Send the mail"
      iex> MishkaAutomation.Engine.Helpers.step_name(%{"id" => "tool_send", "name" => ""})
      "tool_send"
  """
  @spec step_name(map()) :: String.t()
  def step_name(%{"name" => name}) when is_binary(name) and name != "", do: name
  def step_name(%{"id" => id}), do: id

  @doc """
  `step_name/1` of the step `id` among `steps` (a run's steps by key), its key when they hold no
  such step.

      iex> MishkaAutomation.Engine.Helpers.step_name(%{"a" => %{"id" => "a", "name" => "Work a"}}, "a")
      "Work a"
      iex> MishkaAutomation.Engine.Helpers.step_name(%{}, "gone")
      "gone"
  """
  @spec step_name(map(), String.t()) :: String.t()
  def step_name(steps, id), do: step_name(steps[id] || %{"id" => id})

  @doc """
  What a guarded write of the engine's answered: `{:ok, record}`, or `:stale` when its filter let
  nothing through (its record moved on first). Any other error is raised.

      iex> MishkaAutomation.Engine.Helpers.moved({:ok, :written})
      {:ok, :written}
      iex> stale = Ash.Error.Changes.StaleRecord.exception([])
      iex> MishkaAutomation.Engine.Helpers.moved({:error, Ash.Error.to_error_class(stale)})
      :stale
  """
  @spec moved({:ok, record} | {:error, term()}) :: {:ok, record} | :stale when record: term()
  def moved({:ok, record}), do: {:ok, record}

  def moved({:error, %Ash.Error.Invalid{errors: errors} = error}) do
    case Enum.all?(errors, &match?(%Ash.Error.Changes.StaleRecord{}, &1)) do
      true -> :stale
      false -> raise error
    end
  end

  def moved({:error, error}), do: raise(Ash.Error.to_error_class(error))
end
