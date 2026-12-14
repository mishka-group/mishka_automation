# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentStatus do
  @moduledoc """
  The "Test the connection" step of the builder's "Connect an agent" dialog (ADR 0031, amendment
  "The builder connects an agent in a dialog"): on the builder's `"builder:agent:status"` event,
  whether a notification on the guide's `connect` topics
  (`MishkaAutomation.Hooks.BuilderAgentConnect.connect_topics/1`) is this person's agent showing up
  on the hub since the test began. No query: the notification says it all.

  The payload is `%{section:, resource_id:, site_id:, actor:, since:, key_id:, message:,
  status: nil}`, `key_id` the key the dialog made (nil while the person signs in through the
  browser). The answer sets `status`:

    * `%{state: :signed_in, name:, at:}` for a browser sign-in of this person made since then
      (`MishkaAutomation.HubClient :sign_in`), when no key was made here;
    * `%{state: :called, name: nil, at:}` for a call of this person's, through the key made here,
      or through any sign-in when none was;
    * nil for anything else: another person's, an older one, another key's.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:status", initial: %{priority: 50}

  alias MishkaAutomation.{HubCall, HubClient}

  @impl true
  def call(%{status: nil, actor: %{id: user_id}, since: %DateTime{} = since} = payload) do
    new_payload = %{payload | status: status(payload[:message], user_id, since, payload[:key_id])}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc """
  What `message` says of `user_id`'s agent since `since`, through the key `key_id` (nil for a
  browser sign-in), as the moduledoc says.
  """
  @spec status(term(), String.t(), DateTime.t(), String.t() | nil) :: map() | nil
  def status(%{data: %HubClient{kind: :agent, user_id: user_id} = client}, user_id, since, nil),
    do: since(client.inserted_at, since, %{state: :signed_in, name: client.name})

  def status(
        %{data: %HubCall{user_id: user_id, client_id: client_id} = call},
        user_id,
        since,
        key_id
      )
      when is_binary(client_id) and (is_nil(key_id) or client_id == key_id),
      do: since(call.inserted_at, since, %{state: :called, name: nil})

  def status(_message, _user_id, _since, _key_id), do: nil

  defp since(%DateTime{} = at, since, status) do
    case DateTime.compare(at, since) do
      :lt -> nil
      _new -> Map.put(status, :at, at)
    end
  end

  defp since(_never, _since, _status), do: nil
end
