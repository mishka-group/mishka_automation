# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.Machine do
  @moduledoc """
  The machine a run of the suite "Coding agents" tries (`MishkaAutomation.Coding.Eval.Subject`): one whose
  runner starts its agent by itself, since nobody sits at it while a suite runs.

  Of several it is the first by name, those that called in the last hour before the others and those that work
  for more of the suite's projects before those. So a run asks the same machine as long as it goes on, and one
  that is away for a moment is not left for another.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingMachine}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Coding.Dispatch.Ready

  @near 3600

  @typedoc "A machine with what it starts agents with."
  @type t :: %{machine: CodingMachine.t(), ready: Ready.t()}

  @doc "The machine of `site_id` that tries the cases of `project_ids`, or in one sentence what is missing. One query."
  @spec pick(String.t(), [String.t()]) :: {:ok, t()} | {:error, String.t()}
  def pick(site_id, project_ids) do
    machines = read([site_id])

    with :ok <- on(site_id),
         {:ok, picked} <- machines |> in_line(project_ids) |> first(),
         :ok <- checked(machines),
         do: {:ok, picked}
  end

  defp on(site_id) do
    if Coding.on?(site_id),
      do: :ok,
      else: {:error, said(gettext_noop("Coding agents are switched off on this site."))}
  end

  defp in_line(machines, project_ids) do
    near = DateTime.add(DateTime.utc_now(), -@near, :second)

    Enum.sort_by(machines, fn machine ->
      {not DateTime.after?(machine.seen_at || ~U[1970-01-01 00:00:00Z], near),
       length(project_ids -- machine.project_ids), machine.name}
    end)
  end

  defp first([]) do
    {:error,
     said(
       gettext_noop(
         "No machine that starts a coding agent by itself is paired with this site. Pair one on the page Coding agents."
       )
     )}
  end

  defp first([one | _others] = machines) do
    Enum.find_value(machines, fn machine ->
      case stand(machine) do
        {:ok, ready} -> {:ok, %{machine: machine, ready: ready}}
        _not_ready -> nil
      end
    end) || not_ready(one)
  end

  defp not_ready(machine) do
    {:error, why} = stand(machine)

    {:error,
     said(gettext_noop("{$machine} is not ready. {$why}"),
       machine: to_string(machine.name),
       why: why
     )}
  end

  defp stand(%{paused_at: %DateTime{}}), do: {:error, gettext("It is paused.")}
  defp stand(machine), do: Ready.of(machine)

  # The agent only starts; the checks run on the server runner, which is one of the machines read.
  defp checked(machines),
    do: if(Enum.any?(machines, &(&1.kind == :server)), do: :ok, else: {:error, Checks.no_place()})

  @doc "The sites no case can run on now, each with why in a few words. One query for all of them."
  @spec unready([String.t()]) :: %{optional(String.t()) => String.t()}
  def unready([]), do: %{}

  def unready(site_ids) do
    of_site = site_ids |> read() |> Enum.group_by(& &1.site_id)

    for site_id <- site_ids,
        why = missing(site_id, of_site[site_id] || []),
        into: %{},
        do: {site_id, why}
  end

  defp missing(site_id, machines) do
    cond do
      not Coding.on?(site_id) ->
        gettext("coding agents are not switched on")

      not Enum.any?(machines, &match?({:ok, _ready}, stand(&1))) ->
        gettext("no paired machine that starts an agent by itself")

      checked(machines) != :ok ->
        gettext("no server runner for the checks")

      true ->
        nil
    end
  end

  # The server runner may start agents too.
  defp read(site_ids) do
    CodingMachine
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.load(:seen_at)
    |> Ash.Query.filter(
      site_id in ^site_ids and kind != :mcp and is_nil(unpaired_at) and not is_nil(key_hash)
    )
    |> Ash.read!(authorize?: false, page: false)
  end

  # Kept on the run as data, so with no marks around its values.
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
