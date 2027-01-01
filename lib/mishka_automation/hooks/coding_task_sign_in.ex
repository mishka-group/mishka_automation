# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CodingTaskSignIn do
  @moduledoc """
  Signing in to the MCP hub with the token of one coding task (`mtask_…`,
  `MishkaAutomation.Coding.Dispatch.Token`), on `"hub:sign_ins"` (`MishkaAutomation.Hub.Auth`): the agent a
  runner started. It is the hub client of the machine (`MishkaAutomation.Coding.Dispatch.Ready.client/1`),
  kept to that task: `MishkaAutomation.Hub.Auth` gives its caller `tools/0` and nothing else, and those
  answer for that task alone.

  A token that starts with another word is left to the next way.
  """

  use MishkaInstaller.Event.Hook, event: "hub:sign_ins", initial: %{priority: 12}

  alias MishkaAutomation.Coding.Dispatch.Token
  alias MishkaAutomation.HubClient

  @tools ~w(tasks.context tasks.skill tasks.progress tasks.ask tasks.release tasks.submit)

  @doc "The tools such an agent has."
  @spec tools() :: [String.t()]
  def tools, do: @tools

  @impl true
  def call(%{token: "mtask_" <> _signed = token, site_id: site_id, client: nil} = data),
    do: {:reply, :halt, %{data | client: client(site_id, token)}}

  def call(data), do: {:reply, data}

  defp client(site_id, token) do
    with {:ok, %{machine: %{hub_client_id: client_id}} = task} when is_binary(client_id) <-
           Token.task(site_id, token),
         {:ok, %HubClient{kind: :runner} = client} <-
           Ash.get(HubClient, client_id,
             tenant: site_id,
             load: HubClient.sign_in_loads(),
             authorize?: false
           ) do
      Ash.Resource.put_metadata(client, :coding_task, task.id)
    else
      _none -> nil
    end
  end
end
