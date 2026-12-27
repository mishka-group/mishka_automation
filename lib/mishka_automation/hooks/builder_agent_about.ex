# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderAgentAbout do
  @moduledoc """
  What the hub says of one agent on an editor, for the details its activity row opens (ADR 0031,
  amendment "The builder connects an agent in a dialog"): on the builder's `"builder:agent:about"`
  event, the MCP it came through with its address, its key's or sign-in's page on the hub, and how
  many calls it made today.

  The payload is `%{section:, resource_id:, site_id:, actor:, agent: %{client_id, name, app, via},
  about: nil}`. The answer sets `about` to `%{mcp: %{label, address}, hub: %{href, label},
  calls_today}`: the MCP from the groups in memory (`MishkaAutomation.Hub.Page.Facts`), the page
  only for an agent that names its key (`client_id`), and the count in one query on
  `MishkaAutomation.HubCall` since midnight UTC. A payload another plugin answered passes through.
  """
  use MishkaInstaller.Event.Hook, event: "builder:agent:about", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Routes

  @impl true
  def call(%{about: nil, site_id: site_id, agent: %{} = agent} = payload)
      when is_binary(site_id) do
    new_payload = %{payload | about: about(site_id, agent)}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  @doc "What the moduledoc says the hub knows of `agent` on `site_id`."
  @spec about(String.t(), map()) :: map()
  def about(site_id, agent) do
    %{
      mcp: mcp(site_id, agent[:via]),
      hub: hub(agent[:client_id]),
      calls_today: calls_today(site_id, agent[:client_id])
    }
  end

  defp mcp(site_id, "" <> via) do
    %{label: Facts.group_label(via), address: address(Facts.origin(site_id), via)}
  end

  defp mcp(_site_id, _none), do: nil

  defp address("", _via), do: nil
  defp address(origin, via), do: Facts.address(origin, Facts.group_path(via))

  defp hub("" <> client_id),
    do: %{href: Routes.hub_client_path(client_id), label: gettext("Open on the hub")}

  defp hub(_none), do: nil

  defp calls_today(site_id, "" <> client_id) do
    midnight = SiteClock.day_start(site_id)

    HubCall
    |> Ash.Query.filter(client_id == ^client_id and inserted_at >= ^midnight)
    |> Ash.count(tenant: site_id, authorize?: false)
    |> case do
      {:ok, count} -> count
      {:error, _error} -> nil
    end
  end

  defp calls_today(_site_id, _none), do: nil
end
