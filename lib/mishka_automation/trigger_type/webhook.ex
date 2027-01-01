# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType.Webhook do
  @moduledoc """
  The core trigger type `webhook`: another service calls the trigger's own address,
  `/webhooks/automation/<id>/<token>` (`MishkaAutomationWeb.WebhookController`). Its secret is
  made when the trigger is added, sealed on the row, and shown once.

  The card's code box (`code/2`) is the working address when the address holds no secret: a
  signed webhook's or an unchecked one's `<token>` is the secret's first eight characters
  (`secret_hint`), which the address may show. A webhook checked by "a secret in the address"
  holds the whole secret there, so its card shows only the hint and an ellipsis, a sealed
  address no caller can use (`sealed?/1`), and a new secret is the way to a new one.
  """
  use MishkaAutomation.TriggerType,
    key: "webhook",
    label: "A webhook",
    summary: "Another service calls an address.",
    settings: MishkaAutomation.Workflow.Trigger.Webhook,
    icon: "link",
    started_by: :webhook,
    words: :outside,
    source: "webhook",
    example: "/webhooks/automation/<id>/<token>"

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def asked_by, do: "HTTP, API, callback, POST, another service"

  @impl true
  def gives,
    do: [%{name: "<name>", doc: gettext("Each name of the JSON the caller sent.")}]

  @impl true
  def title(%{"verify" => "none"}), do: gettext("A webhook, not signed")
  def title(%{"verify" => "address"}), do: gettext("A webhook with a secret address")
  def title(_settings), do: gettext("A signed webhook")

  @impl true
  def code(settings, %{trigger: %{id: id} = trigger} = context) do
    address = address(context[:host], id, Map.get(trigger, :secret_hint) || "")
    if sealed?(settings), do: address <> "…", else: address
  end

  def code(_settings, _context), do: "/webhooks/automation/<id>/<token>"

  @doc "Whether a webhook with `settings` holds its whole secret in its address, shown only once."
  @spec sealed?(map()) :: boolean()
  def sealed?(%{"verify" => "address"}), do: true
  def sealed?(_settings), do: false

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
