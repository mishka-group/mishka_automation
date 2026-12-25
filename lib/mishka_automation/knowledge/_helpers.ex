# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Helpers do
  @moduledoc """
  What Knowledge's modules that call a plugin's service share (`MishkaAutomation.Knowledge.Embedder`,
  `MishkaAutomation.Knowledge.Reranker`).
  """

  @doc """
  Runs `call` and answers what it answers, in a process of its own when this one may hold only so
  much memory (`Process.flag(:max_heap_size, …)`), as a memory run's does: what a service builds on its
  way to a short answer, such as ReqLLM's list of every model it knows, would end the run. The process is
  linked, so it ends with the run; what `call` raises is raised here. Anywhere else it only runs
  `call`: a script lifts its limit itself (`MishkaAutomation.Script.uncounted/2`).

      iex> MishkaAutomation.Knowledge.Helpers.apart(fn -> :answer end)
      :answer
  """
  @spec apart((-> answer)) :: answer when answer: term()
  def apart(call) when is_function(call, 0) do
    case Process.info(self(), :max_heap_size) do
      {:max_heap_size, %{size: 0}} -> call.()
      _limited -> call |> beside() |> answered()
    end
  end

  # Caught in the process and raised again in the caller, since the link would end the caller
  # before it could say what went wrong.
  defp beside(call) do
    fn ->
      try do
        {:answered, call.()}
      catch
        kind, reason -> {:raised, kind, reason, __STACKTRACE__}
      end
    end
    |> Task.async()
    |> Task.await(:infinity)
  end

  defp answered({:answered, answer}), do: answer
  defp answered({:raised, kind, reason, stacktrace}), do: :erlang.raise(kind, reason, stacktrace)
end
