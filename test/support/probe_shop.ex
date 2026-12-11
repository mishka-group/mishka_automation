# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ProbeShop do
  @moduledoc """
  A test extension that knows nothing of Automation: it fires its own events with plain maps, as a
  shop fires `"shop:order:paid"`. Automation finds them in its compiled code
  (`MishkaInstaller.Event.Discovery`) and taps the ones a trigger names, with no listener here.
  """

  alias MishkaInstaller.Event.Hook

  @doc "An order was paid: the order, what it granted, and the order's site."
  @spec paid(map(), [map()], String.t()) :: term()
  def paid(order, grants, site_id),
    do: Hook.call("probe_shop:order:paid", %{order: order, grants: grants, site_id: site_id})

  @doc "An order was refunded, on its site."
  @spec refunded(map(), String.t()) :: term()
  def refunded(order, site_id),
    do: Hook.call("probe_shop:order:refunded", %{order: order, site_id: site_id})

  @doc "May an order be placed? A question the shop asks before it does."
  @spec before_place(map(), String.t()) :: term()
  def before_place(order, site_id),
    do: Hook.call("probe_shop:order:before_place", %{order: order, site_id: site_id})
end
