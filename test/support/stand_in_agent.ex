# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StandInAgent do
  @moduledoc """
  A coding agent for tests: a paired machine and the hub client that calls the `tasks.*` tools as
  its agent does, through the hub's door.
  """

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaAutomation.Test.HubLua, only: [caller: 3]

  import MishkaAutomation.Test.HubToolCase,
    only: [assert_allowed: 1, assert_denied: 1, call_tool: 3]

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaCmsCore.Install.Extensions

  @doc "A machine of the test's `:site` and `:project`, paired by its `:admin`, and its `agent`. `opts` are the machine's."
  @spec agent!(map(), keyword()) :: %{machine: struct(), agent: struct()}
  def agent!(ctx, opts \\ []) do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)

    machine =
      [project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
      |> Keyword.merge(opts)
      |> coding_machine()
      |> generate()

    {:ok, machine} =
      Machines.pair_agent(
        %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id},
        machine.__metadata__.code
      )

    agent = caller(ctx.admin, ctx.site.id, client_id: key.id, group: "dev", read_only: false)
    %{machine: machine, agent: agent}
  end

  @doc "Moves the site's time zone so that its clock shows the hour `hour` now."
  @spec hour!(map(), 0..23) :: :ok
  def hour!(ctx, hour) do
    # "Etc/GMT-3" is three hours ahead of UTC.
    ahead = Integer.mod(hour - DateTime.utc_now().hour + 11, 24) - 11
    zone = "Etc/GMT" <> if(ahead > 0, do: "-", else: "+") <> to_string(abs(ahead))

    {:ok, _saved} =
      MishkaCmsCore.Settings.put(Defaults.key("timezone"), zone, site_id: ctx.site.id)

    :ok
  end

  @doc "What `tool` answers the agent, its names as atoms."
  @spec call!(struct(), String.t(), map()) :: map()
  def call!(agent, tool, input \\ %{}),
    do: agent |> call_tool(tool, input) |> assert_allowed() |> Map.delete("made") |> named()

  @doc "The refusal of `tool` as text."
  @spec refused(struct(), String.t(), map()) :: String.t()
  def refused(agent, tool, input) do
    agent
    |> call_tool(tool, input)
    |> assert_denied()
    |> inspect(limit: :infinity, printable_limit: :infinity)
  end

  @doc "Takes the oldest ready task and answers what `tasks.context` says of it."
  @spec take!(struct()) :: map()
  def take!(agent) do
    %{ready: [%{task_id: id} | _more]} = call!(agent, "tasks.list")
    call!(agent, "tasks.claim", %{"task_id" => id})
    call!(agent, "tasks.context", %{"task_id" => id})
  end

  @doc "Hands work in for the task `id`: `given` beside its summary."
  @spec hand_in!(struct(), String.t(), map()) :: map()
  def hand_in!(agent, id, given \\ %{}),
    do: call!(agent, "tasks.submit", Map.merge(%{"task_id" => id, "summary" => "Done"}, given))

  defp named(%{} = answer) when not is_struct(answer),
    do: Map.new(answer, fn {key, value} -> {String.to_existing_atom(key), named(value)} end)

  defp named(list) when is_list(list), do: Enum.map(list, &named/1)
  defp named(value), do: value
end
