# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelDeliveryAgain do
  @moduledoc """
  A person sends a message that was not delivered once more (`MishkaAutomation.ChannelDelivery`,
  `:again`): it goes back in its room's queue with its tries counted anew, and is sent in its turn.
  The parts the platform took stay taken. A message that arrived, or still waits, is refused.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute

  @impl true
  def change(%{data: %{state: state}} = changeset, _opts, _context)
      when state in [:failed, :uncertain] do
    changeset
    |> Changeset.filter(Ash.Expr.expr(state == ^state))
    |> Changeset.force_change_attributes(%{
      state: :queued,
      tries: 0,
      note: nil,
      send_after: nil,
      down_since: nil
    })
    |> Changeset.after_action(fn _changeset, delivery ->
      AshOban.run_trigger(delivery, :send, tenant: delivery.site_id)
      {:ok, delivery}
    end)
  end

  def change(changeset, _opts, _context),
    do:
      Changeset.add_error(
        changeset,
        InvalidAttribute.exception(
          field: :state,
          message: gettext("Only a message that was not delivered can be sent again.")
        )
      )
end
