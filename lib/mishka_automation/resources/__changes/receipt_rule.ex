# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ReceiptRule do
  @moduledoc """
  Keeps the rule of a new `MishkaAutomation.Alert` whole for what it counts. On receipts (the source
  `"receipt"`) it fills `receipt_status` (`"failed"` when none is picked) and the `level` that goes
  with it, drops `contains`, and refuses a person who may not read receipts themselves, so an alert
  never tells its maker of one they could not open. On the log's lines it drops `operation`,
  `receipt_status` and `stage`. No query: the permissions are the actor's own.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Alert.OnReceipts
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @impl true
  def change(changeset, _opts, context) do
    case Changeset.get_attribute(changeset, :source) == OnReceipts.source() do
      true -> changeset |> on_receipts() |> readable(context.actor)
      false -> Changeset.force_change_attributes(changeset, none())
    end
  end

  defp none, do: %{operation: nil, receipt_status: nil, stage: nil}

  defp on_receipts(changeset) do
    status = Changeset.get_attribute(changeset, :receipt_status) || "failed"

    Changeset.force_change_attributes(changeset,
      receipt_status: status,
      level: OnReceipts.level(status),
      contains: nil
    )
  end

  defp readable(changeset, nil), do: changeset

  defp readable(changeset, actor) do
    reader = AccessPermissions.with_permissions(actor)

    case AccessPermissions.match?(reader, %{}, permissions: [OnReceipts.permission()]) do
      true ->
        changeset

      false ->
        Changeset.add_error(changeset,
          field: :source,
          message: gettext("You may not read receipts, so an alert cannot tell you of them.")
        )
    end
  end
end
