# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Clean do
  @moduledoc """
  Takes private details out of what an eval example is made of (#331), with every installed
  `MishkaAutomation.Evals.Cleaner`: secrets, email addresses, profile addresses, phone numbers, long
  numbers and the names of the run's people. Each becomes a fixed word (`[email]`, `[name]`).

  A value that is an email address and nothing else becomes `person@example.com`, so a field that takes
  an address still takes it when the example runs.

  It reads the values of a map and a list, never their names. A cleaner that fails answers
  `{:error, label}` and nothing is cleaned.
  """

  alias MishkaAutomation.Evals.Cleaner
  alias MishkaAutomation.{Events, Plugins}
  alias MishkaAutomation.Helpers.Chain

  @doc "`value`, a text or any data of texts, without its private details."
  @spec value(term(), Cleaner.context()) :: {:ok, term()} | {:error, String.t()}
  def value(value, context) do
    Enum.reduce_while(Plugins.all(:eval_cleaners), {:ok, value}, fn cleaner, {:ok, value} ->
      case each(value, cleaner, context) do
        {:ok, cleaned} -> {:cont, {:ok, cleaned}}
        :failed -> {:halt, {:error, cleaner.info().label}}
      end
    end)
  end

  defp each(text, cleaner, context) when is_binary(text) do
    case String.match?(text, ~r/\A\s*[^@\s]+@[^@\s]+\.[^@\s]+\s*\z/) do
      true -> {:ok, "person@example.com"}
      false -> cleaned(text, cleaner, context)
    end
  end

  defp each(list, cleaner, context) when is_list(list), do: all(list, cleaner, context)

  defp each(map, cleaner, context) when is_map(map) and not is_struct(map) do
    {names, values} = Enum.unzip(map)

    with {:ok, cleaned} <- all(values, cleaner, context),
         do: {:ok, names |> Enum.zip(cleaned) |> Map.new()}
  end

  defp each(other, _cleaner, _context), do: {:ok, other}

  defp all(values, cleaner, context) do
    values
    |> Enum.reduce_while([], fn value, done ->
      case each(value, cleaner, context) do
        {:ok, cleaned} -> {:cont, [cleaned | done]}
        :failed -> {:halt, :failed}
      end
    end)
    |> case do
      :failed -> :failed
      done -> {:ok, Enum.reverse(done)}
    end
  end

  defp cleaned(text, cleaner, context) do
    ask = fn -> cleaner.clean(text, context) end

    case Chain.attempt(Events.eval_clean(), cleaner, ask, &text?/1) do
      {:ok, {:ok, cleaned}} -> {:ok, cleaned}
      :failed -> :failed
    end
  end

  defp text?({:ok, text}), do: is_binary(text)
  defp text?(_other), do: false
end
