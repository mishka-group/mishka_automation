# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Webhook do
  @moduledoc """
  The core trigger type `webhook`: another service calls the trigger's own address,
  `/webhooks/automation/<id>/<token>` (`MishkaAutomationWeb.WebhookController`). Its secret is
  made when the trigger is added, sealed on the row, and shown once.
  """
  use MishkaAutomation.TriggerType,
    key: "webhook",
    label: "A webhook",
    summary: "Another service calls an address.",
    settings: MishkaAutomation.Workflow.Trigger.Webhook,
    icon: "link",
    started_by: :webhook,
    source: "webhook",
    example: "/webhooks/automation/<id>/<token>"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def title(%{"verify" => "none"}), do: gettext("A webhook, not signed")
  def title(%{"verify" => "address"}), do: gettext("A webhook with a secret address")
  def title(_settings), do: gettext("A signed webhook")

  @impl true
  def code(_settings, %{trigger: %{id: id} = trigger} = context),
    do: address(context[:host], id, Map.get(trigger, :secret_hint) || "") <> "…"

  def code(_settings, _context), do: "/webhooks/automation/<id>/<token>"

  @doc """
  The address another service calls for the webhook trigger `id` with `token`, on the site's
  `host`: the scheme and port are the ones the endpoint answers on, as every site address is written
  (`MishkaCmsCore.Helpers.site_url/2`), so a local server's `:4000` is kept and production's 443 is
  left out. A site with no host reads `<site host>`.

      address("shop.example.com", id, "m2EnimKF")
      #=> "https://shop.example.com/webhooks/automation/<id>/m2EnimKF"
  """
  @spec address(String.t() | nil, String.t(), String.t()) :: String.t()
  def address(host, id, token),
    do:
      MishkaCmsCore.Helpers.site_url(host || "<site host>", "/webhooks/automation/#{id}/#{token}")
end
