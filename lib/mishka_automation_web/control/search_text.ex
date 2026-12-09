# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.SearchText do
  @moduledoc """
  The Control room log's filter bar reads what a person typed as they typed it, tags and all
  (`MishkaGervaz.Table.Web.Events.SanitizationHandler`), trimmed and cut at 120 characters.

  A log line can hold `<script>` or `<b>` as text, so the search looks for those words; gervaz's
  default would strip them, search other words than the box shows, and put those in the address.
  The text only reaches the read as an argument and the page as escaped text, never as markup.
  """
  use MishkaGervaz.Table.Web.Events.SanitizationHandler

  @impl true
  def sanitize(value) when is_binary(value), do: value |> String.trim() |> String.slice(0, 120)
  def sanitize(value), do: value
end
