# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerCells do
  @moduledoc """
  The words and colours of an outside server (`MishkaAutomation.HubServer`) on the hub pages: its
  health, how callers sign in, and the policy of each of its tools.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers

  @dots %{
    healthy: "bg-[#2fa36b]",
    slow: "bg-[#d99a2b]",
    reading: "bg-[#d99a2b] animate-[mk-pulse_2s_infinite]",
    unreachable: "bg-[#c4566f]",
    paused: "bg-[#cfcdc6]"
  }

  @doc "The class of a health's dot."
  @spec dot(atom()) :: String.t()
  def dot(health), do: Map.get(@dots, health, "bg-[#cfcdc6]")

  @doc "A health in words."
  @spec health_text(atom()) :: String.t()
  def health_text(:healthy), do: gettext("Healthy")
  def health_text(:slow), do: gettext("Slow")
  def health_text(:reading), do: gettext("Reading its tools")
  def health_text(:unreachable), do: gettext("Unreachable")
  def health_text(:paused), do: gettext("Paused")
  def health_text(_health), do: gettext("Unknown")

  @doc "How callers sign in at a server, in words."
  @spec auth_text(String.t() | nil) :: String.t()
  def auth_text(key) do
    case Servers.auth(key) do
      %{label: label} -> Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)
      nil -> key || ""
    end
  end

  @doc "A tool's policy in words."
  @spec policy_text(atom()) :: String.t()
  def policy_text(:alone), do: gettext("Alone")
  def policy_text(:ask), do: gettext("Ask first")
  def policy_text(:never), do: gettext("Never")
  def policy_text(_policy), do: gettext("Ask first")
end
