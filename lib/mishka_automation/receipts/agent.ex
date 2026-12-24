# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Agent do
  @moduledoc """
  An agent's and a script's own reading of the receipts (#83): two generic actions, behind the MCP
  hub's `receipts.read` and `receipts.recent` (`MishkaAutomation.Hooks.HubTools`) and behind the
  JSON:API routes of `MishkaAutomation`, so all of them answer the same.

  `:read_receipt` answers one receipt (`MishkaAutomation.Receipts.fetch/3`): from this node's memory
  while the core holds it, so an agent sees the receipt of what it just did, else the saved row.
  `:read_recent` answers a short list from the saved rows, newest first; the stages come from
  `:read_receipt`.

  No policy here: a receipt is read as the person the agent acts for, on the call's site, by the
  receipts' own rule (`MishkaAutomation.Resources.Checks.ReceiptReader`). One the person may not
  read is "not found", as an id that is not there is, after the same one query.

  Their names start with `read_`, so a read-only key may call them and they run alone.
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [AshJsonApi.Resource, AshLua.Resource]

  json_api do
    type "receipt"
  end

  lua do
    expose? false
  end

  @statuses [:verified, :partial, :unverified, :failed]

  actions do
    action :read_receipt, :map do
      description "One receipt: what the CMS itself verified of a change, stage by stage, whatever the tool answered. If the status is not verified, read the stage that stopped it (stopped_at) and tell the user which layer it was. While pending_stages is not empty, ask again later: those stages are not failed."

      argument :id, :string,
        allow_nil?: false,
        constraints: [max_length: 64],
        description:
          "The receipt's id (rcpt_...), as a tool's answer gave it in receipt, or as receipts.recent lists it."

      run MishkaAutomation.Resources.Actions.ReadReceipt
    end

    action :read_recent, :map do
      description "The latest receipts, newest first: each with its operation, status, record and the first stage not verified. Read one with receipts.read for its stages."

      argument :operation, :string,
        constraints: [max_length: 200],
        description: "Only of this operation, such as blog:post:publish."

      argument :status, :atom,
        constraints: [one_of: @statuses],
        description: "Only of this status."

      argument :subject_id, :string,
        constraints: [max_length: 120],
        description: "Only of the record with this id."

      argument :since, :utc_datetime_usec,
        description: "Only those that ended at this time or later."

      argument :limit, :integer,
        default: 20,
        constraints: [min: 1, max: 100],
        description: "At most this many."

      run MishkaAutomation.Resources.Actions.ReadReceipt
    end
  end
end
