# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Redirects do
  @moduledoc "The site's redirects and rewrites (`MishkaCmsCore.Runtime.Redirect`), named by their address."
  use MishkaAutomation.Theme.Part,
    key: "redirects",
    label: "Redirects",
    summary: "The old addresses it sends on to new ones.",
    order: 70,
    resource: MishkaCmsCore.Runtime.Redirect,
    identity: [:from_path, :from_query],
    fields: [:from_path, :from_query, :kind, :to, :status, :active, :description]
end
