# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind.WebhookSecret do
  @moduledoc """
  The core connection kind `webhook_secret`: the other side signs what it sends and the signature
  is checked with it. It is never sent, so it needs no hosts and no step picks it.
  """
  use MishkaAutomation.ConnectionKind,
    key: "webhook_secret",
    label: "A webhook secret",
    summary: "The other side signs what it sends. We check the signature.",
    sends?: false
end
