# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.Token do
  @moduledoc """
  The token the agent of a runner calls the tools of its task with (#24, ADR 0077). The runner puts it on
  outside of the box, so the agent never has it.

  It names one attempt of one task and is signed with the key of the machine, so nothing is kept of it. It works
  while that machine has the task in that attempt and the attempt goes on. For 10 minutes after
  the task is over it still opens the same tools, which then answer only that and why; a task that is given to
  somebody else, an attempt that ended or a new key of the machine ends it at once.
  """

  require Ash.Query

  alias MishkaAutomation.Coding.{Dispatch, Machines}
  alias MishkaAutomation.Coding.Dispatch.Tried
  alias MishkaAutomation.CodingTask

  @lead "mtask_"
  @told_minutes 10

  @doc "What every token starts with."
  @spec lead() :: String.t()
  def lead, do: @lead

  @doc "The token of `task` in its attempt on `machine`."
  @spec new(map(), CodingTask.t()) :: String.t()
  def new(machine, task) do
    named = Ecto.UUID.dump!(task.id) <> <<task.attempt::32>>

    @lead <>
      Base.url_encode64(named <> Machines.Code.sign(machine.key_hash, named), padding: false)
  end

  @doc "The task of `site_id` that `token` opens, with its machine, or `:none`. One read."
  @spec task(String.t(), String.t()) :: {:ok, CodingTask.t()} | :none
  def task(site_id, @lead <> rest) do
    with {:ok, <<id::binary-size(16), attempt::32, signed::binary>>} <-
           Base.url_decode64(rest, padding: false),
         %{machine: %{key_hash: key_hash, unpaired_at: nil}} = task when is_binary(key_hash) <-
           read(site_id, Ecto.UUID.load!(id), attempt),
         true <- Machines.Code.signed?(key_hash, <<id::binary, attempt::32>>, signed),
         true <- open?(task) do
      {:ok, task}
    else
      _not_one -> :none
    end
  end

  def task(_site_id, _another), do: :none

  defp read(site_id, id, attempt) do
    CodingTask
    |> Ash.Query.filter(id == ^id and attempt == ^attempt and not is_nil(machine_id))
    |> Ash.Query.load(:machine)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp open?(%{ended_at: %DateTime{} = at}),
    do: DateTime.diff(DateTime.utc_now(), at, :minute) < @told_minutes

  defp open?(task) do
    tried = Tried.of(task)

    task.state in CodingTask.held() and Tried.this?(tried, task) and not tried.over and
      System.os_time(:second) - tried.sent < (Dispatch.minutes() + @told_minutes) * 60
  end
end
