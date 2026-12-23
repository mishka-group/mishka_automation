# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.PairAgent do
  @moduledoc """
  The hub tool `machines.pair`: ties a machine to the agent that sent its code
  (`MishkaAutomation.Coding.Machines.pair_agent/2`). It works only as a call of an agent through
  the hub, since the machine is that agent's own sign-in.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.Coding.Machines

  @impl true
  def run(input, _opts, %{actor: actor, tenant: site_id}) do
    caller = %{site_id: site_id, client_id: client_id(input.context), user_id: actor && actor.id}

    case Machines.pair_agent(caller, input.arguments.pairing_token) do
      {:ok, machine} ->
        {:ok,
         %{
           machine: to_string(machine.name),
           tasks_at_once: machine.at_once,
           next: "Call tasks.list to see the work that is ready."
         }}

      {:error, sentence} ->
        {:error, InvalidArgument.exception(field: :pairing_token, message: sentence)}
    end
  end

  defp client_id(%{shared: %{hub: %{client_id: id}}}), do: id
  defp client_id(_context), do: nil
end
