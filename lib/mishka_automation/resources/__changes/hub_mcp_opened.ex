# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubMcpOpened do
  @moduledoc """
  What opening an MCP to anyone (`MishkaAutomation.HubMcp`, `access` becoming `:open`, #188 stage
  7) does in the same transaction: every live key and agent sign-in of its address is revoked with
  the reason (an open MCP takes none), and the opening is one line of the activity log with who
  and why (`MishkaAutomation.ToolChange`, kind `:mcp_opened`, `MishkaAutomation.Activity.ToolChanges`).
  An MCP that was already open, or is not open, passes untouched.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :open, :opened]` (`event/0`) once it is open, with the
      measurement `:revoked` (the clients revoked) and the metadata `:site_id`, `:mcp_id` and
      `:key`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{HubClient, ToolChange}

  @event [:mishka_cms, :automation_hub, :open, :opened]

  @doc "The telemetry event of an MCP opened to anyone, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def change(changeset, _opts, context) do
    opening? =
      Ash.Changeset.get_attribute(changeset, :access) == :open and
        (changeset.action_type == :create or changeset.data.access != :open)

    case opening? do
      true ->
        why = Ash.Changeset.get_argument(changeset, :why)
        Ash.Changeset.after_action(changeset, fn _changeset, mcp -> opened(mcp, why, context) end)

      false ->
        changeset
    end
  end

  defp opened(mcp, why, context) do
    reason = plain("default", gettext_noop("Its MCP was opened to anyone: {$why}"), why: why)

    with %Ash.BulkResult{status: :success, records: records} <- revoked(mcp, reason),
         {:ok, _line} <- line(mcp, why, context) do
      :telemetry.execute(@event, %{revoked: length(records || [])}, %{
        site_id: mcp.site_id,
        mcp_id: mcp.id,
        key: mcp.key
      })

      {:ok, mcp}
    else
      %Ash.BulkResult{errors: errors} -> {:error, errors}
      {:error, error} -> {:error, error}
    end
  end

  defp revoked(mcp, reason) do
    HubClient
    |> Ash.Query.filter(group == ^mcp.key and is_nil(revoked_at))
    |> Ash.bulk_update(:revoke, %{why: String.slice(reason, 0, 300)},
      authorize?: false,
      tenant: mcp.site_id,
      strategy: [:stream],
      return_records?: true,
      return_errors?: true
    )
  end

  defp line(mcp, why, context) do
    ToolChange
    |> Ash.Changeset.for_create(
      :hub_open,
      %{
        tool: "mcp:" <> mcp.key,
        kind: :mcp_opened,
        to: "open",
        reason: String.slice(why || "", 0, 500)
      },
      actor: context.actor,
      tenant: mcp.site_id,
      authorize?: false
    )
    |> Ash.create()
  end
end
