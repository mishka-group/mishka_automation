# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubLiveTrust do
  @moduledoc """
  Keeps the line of the activity log for `MishkaAutomation.HubClient :trust_live` (ADR 0098), in its
  own transaction: a client let to change what is live without asking (`:live_alone`), or set to ask
  again (`:live_asks`), with who and why (`MishkaAutomation.ToolChange :client_live`, which nobody
  calls: a line says what the switch did). The line is announced once both are kept.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.ToolChange
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, _opts, context) do
    why = Ash.Changeset.get_argument(changeset, :why)

    changeset
    |> Ash.Changeset.after_action(fn _changeset, client -> kept(client, why, context.actor) end)
    |> Ash.Changeset.after_transaction(&announced/2)
  end

  defp kept(client, why, actor) do
    line =
      ToolChange
      |> Ash.Changeset.for_create(
        :client_live,
        %{
          kind: (client.live_alone && :live_alone) || :live_asks,
          client_id: client.id,
          reason: why
        },
        actor: actor,
        tenant: client.site_id,
        authorize?: false
      )
      |> Ash.create()

    with {:ok, _line} <- line, do: {:ok, client}
  end

  defp announced(_changeset, {:ok, client}) do
    UnionSource.changed(client.site_id)
    {:ok, client}
  end

  defp announced(_changeset, error), do: error
end
