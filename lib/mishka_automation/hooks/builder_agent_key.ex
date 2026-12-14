# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentKey do
  @moduledoc """
  Makes an access key from the builder's "Connect an agent" dialog (ADR 0031, amendment "The
  builder connects an agent in a dialog"): on the builder's `"builder:agent:key"` event, a key for
  the person on the page, on the MCP whose tools edit that editor's document
  (`MishkaAutomation.Hooks.BuilderAgentConnect.group_of/1`), able to change things, made by
  `MishkaAutomation.HubClient`'s own `:issue` (a site admin) or `:master_issue` (a master, on the
  document's site) through `MishkaAutomation.Scope.create/5`. So the key policy, the person's site,
  the MCP's group check and `MishkaAutomation.Resources.Validations.HubWrites` (a site user's key
  never changes things) decide, as on the hub page.

  The payload is `%{section:, resource_id:, site_id:, actor:, agent:, result: nil}`, `agent` a key
  of `MishkaAutomation.Hub.Connect.agents/0`. The answer sets `result`:

    * `{:ok, %{id, name, prefix, read_only, ends_at, token, blocks}}`: the key, shown once, and the
      agent's setup with the key written in (`MishkaAutomation.Hub.Connect.lines/2`, way `:key`);
    * `{:error, sentence}`: why no key was made, in the action's own words.

  The key is named after the agent in a key's own letters, `"claude-code-builder-a1b2"`, the four
  last ones keeping two keys made in one minute apart (a live key's name is one per site).
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:key", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hooks.BuilderAgentConnect
  alias MishkaAutomation.Hub.{Catalog, Connect, Group}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubClient, Scope}

  @impl true
  def call(%{result: nil, site_id: site_id, actor: actor, agent: agent} = payload)
      when is_binary(site_id) and is_map(actor) and is_binary(agent) do
    new_payload = %{payload | result: make(site_id, Map.get(payload, :section), actor, agent)}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc "Makes the key for `actor` on `site_id`'s MCP of `section`, set up for `agent` (see the moduledoc)."
  @spec make(String.t(), term(), map(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def make(site_id, section, actor, agent_key) do
    with %Group{} = group <- Catalog.group(site_id, BuilderAgentConnect.group_of(section)),
         %Connect{} = agent <- Connect.agent(Connect.agents(), agent_key),
         {:ok, client} <-
           Scope.create(HubClient, :issue, params(agent, group), actor, site_id) do
      {:ok, made(client, agent)}
    else
      {:error, error} -> {:error, sentence(error)}
      _none -> {:error, gettext("This MCP is not open on this site.")}
    end
  end

  defp params(agent, group) do
    suffix = 2 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
    name = agent.key |> String.replace("_", "-") |> String.slice(0, 60)

    %{name: "#{name}-builder-#{suffix}", group: group.key, read_only: false}
  end

  defp made(client, agent) do
    token = client.__metadata__[:token]
    address = client.site_id |> Facts.origin() |> Facts.address(path(client.group))

    %{
      id: client.id,
      name: client.name,
      prefix: client.prefix,
      read_only: client.read_only,
      ends_at: client.ends_at,
      token: token,
      blocks:
        Connect.lines(agent, %{
          address: address,
          name: Connect.client_name(path(client.group)),
          way: :key,
          token: token
        })
    }
  end

  defp path(key) do
    case Catalog.group(key) do
      %Group{} = group -> Group.address(group)
      nil -> key
    end
  end

  defp sentence(%{errors: [first | _rest]}), do: sentence(first)
  defp sentence(%Ash.Error.Forbidden.Policy{}), do: refused()
  defp sentence(%{message: message}) when is_binary(message) and message != "", do: message
  defp sentence(_error), do: refused()

  defp refused,
    do: gettext("You may not make keys on this site. Sign in through the browser instead.")
end
