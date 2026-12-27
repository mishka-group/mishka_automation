# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubMcpTrust do
  @moduledoc """
  When an MCP is made to only read, or to change things again, each of its keys and sign-ins that
  staff let change what is live without asking asks first again (ADR 0098): through the client's own
  `:trust_live`, so each is a line of the activity log, in the same transaction. A trust that no page
  shows while the MCP only reads does not come back with its first tool that writes.

  An MCP opened to anyone only reads too, and needs nothing here: opening it revokes every key and
  sign-in it has (`MishkaAutomation.Resources.Changes.HubMcpOpened`), and it takes no new one.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Resources.Changes.HubLiveTrust

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Ash.Changeset.after_action(fn changeset, mcp ->
      case changeset.data.reads_only == mcp.reads_only do
        true -> {:ok, mcp}
        false -> asks_again(mcp, context.actor)
      end
    end)
    |> HubLiveTrust.after_commit()
  end

  defp asks_again(mcp, actor) do
    why = plain("default", gettext_noop("Read only of its MCP was changed"), [])

    HubClient
    |> Ash.Query.filter(group == ^mcp.key and live_alone and is_nil(revoked_at))
    |> Ash.bulk_update(:trust_live, %{live_alone: false, why: why},
      actor: actor,
      authorize?: false,
      tenant: mcp.site_id,
      context: HubLiveTrust.by_caller(),
      strategy: [:stream],
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> {:ok, mcp}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end
end
