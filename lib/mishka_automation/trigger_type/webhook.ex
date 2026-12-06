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
  def code(_settings, %{trigger: %{id: id} = trigger} = context) do
    host = context[:host] || "<site host>"
    "https://#{host}/webhooks/automation/#{id}/#{Map.get(trigger, :secret_hint) || ""}…"
  end

  def code(_settings, _context), do: "/webhooks/automation/<id>/<token>"
end
