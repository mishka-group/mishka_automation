# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Cut do
  @moduledoc """
  What a model call spent when its process is ended before the call is (#320): a run a person
  stopped, a step past its time limit. The provider may have got the call and bill it, and a killed
  process keeps nothing, so a small process of its own waits beside each call:

    * `watched/2` runs the call. When it ends, whatever it answered, the call kept its own usage row
      and the one beside it is done.
    * When the caller dies first, `keep` is called once with what the provider had reported by then
      (`heard/1`, a stream's first piece usually counts the prompt), or nil when it had said nothing.
      It keeps one usage row, under a key of its own (`suffix/0`): what is not known is said to be
      not known (`cut: true` of `MishkaAutomation.Spend.record/1`), never guessed.

  What the caller held of its budgets is let go as before: with its run's stop
  (`MishkaAutomation.Resources.Actions.EndWork`), else once its time is over
  (`MishkaAutomation.Spend.InFlight`). A node that stops keeps no such row.
  """

  @beside {__MODULE__, :beside}
  @suffix ":cut:"

  @doc "The supervisor of the processes beside the calls."
  @spec tasks() :: module()
  def tasks, do: __MODULE__.Tasks

  @doc "What the key of a cut call's usage row holds, before a part of its own."
  @spec suffix() :: String.t()
  def suffix, do: @suffix

  @doc "The end of one cut call's key: `suffix/0` with a part no other call has."
  @spec new_suffix() :: String.t()
  def new_suffix, do: @suffix <> String.slice(Ecto.UUID.generate(), 0, 8)

  @doc "Runs `call` and answers what it answers; `keep` is called when this process dies in it."
  @spec watched((term() | nil -> term()), (-> result)) :: result when result: term()
  def watched(keep, call) when is_function(keep, 1) and is_function(call, 0) do
    caller = self()

    {:ok, beside} =
      Task.Supervisor.start_child(tasks(), fn ->
        with {:cut, used} <- caller |> Process.monitor() |> wait(nil), do: keep.(used)
      end)

    Process.put(@beside, beside)
    answer = call.()
    Process.delete(@beside)
    send(beside, {__MODULE__, :ended})
    answer
  end

  @doc "What the provider has reported of this process's call so far; nothing outside `watched/2`."
  @spec heard(term()) :: :ok
  def heard(used) do
    with beside when is_pid(beside) <- Process.get(@beside),
         do: send(beside, {__MODULE__, :heard, used})

    :ok
  end

  defp wait(ref, used) do
    receive do
      {__MODULE__, :heard, used} -> wait(ref, used)
      {__MODULE__, :ended} -> :ended
      {:DOWN, ^ref, :process, _caller, _reason} -> {:cut, used}
    end
  end
end
