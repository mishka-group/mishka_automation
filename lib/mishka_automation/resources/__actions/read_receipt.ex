# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ReadReceipt do
  @moduledoc """
  The body of `MishkaAutomation.Receipts.Agent`'s two reads, as the call's actor on the call's site
  and from the surface it came by (the API or the dashboard): `MishkaAutomation.Receipts.fetch/3`
  and `MishkaAutomation.Receipts.list/3`. A receipt that is not there and one the actor may not read
  are the same `Ash.Error.Query.NotFound`.
  """
  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Query.NotFound
  alias MishkaAutomation.{Receipt, Receipts}

  @impl true
  def run(%{action: %{name: :read_receipt}, arguments: %{id: id}}, _opts, context) do
    case Receipts.fetch(id, context.actor, reach(context)) do
      {:ok, receipt} ->
        {:ok, receipt}

      {:error, :not_found} ->
        {:error, NotFound.exception(resource: Receipt, primary_key: %{receipt_id: id})}
    end
  end

  def run(%{action: %{name: :read_recent}, arguments: arguments}, _opts, context),
    do: {:ok, %{"receipts" => Receipts.list(arguments, context.actor, reach(context))}}

  defp reach(context),
    do: [site_id: context.tenant, surface: context.source_context[:shared][:admin_surface]]
end
