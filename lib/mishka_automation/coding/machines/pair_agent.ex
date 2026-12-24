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
        %{key_name: name} = Ash.load!(machine, :key_name, tenant: site_id, authorize?: false)

        {:ok,
         %{
           machine: to_string(machine.name),
           tasks_at_once: machine.at_once,
           signs_in_with: name,
           note:
             "This machine signs in with that key. Unpairing the machine ends it, so a key used for this machine alone is better.",
           next: "Call tasks.list to see the work that is ready."
         }}

      {:error, sentence} ->
        {:error, InvalidArgument.exception(field: :pairing_token, message: sentence)}
    end
  end

  defp client_id(%{shared: %{hub: %{client_id: id}}}), do: id
  defp client_id(_context), do: nil
end
