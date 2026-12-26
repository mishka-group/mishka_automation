# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Finished do
  @moduledoc """
  The CMS event `"mishka_automation:receipt:finished"` (#84): a saved receipt has its answer, so a
  workflow can start on it, like on any CMS event (`MishkaAutomation.Trigger`, the type `event`).
  The writer fires it (`MishkaAutomation.Receipts.Writer`) after the receipt is in the database.

  Its payload, `payload/1`, is ids, statuses and names, never evidence, an error or a permission:

  | Field | What it is |
  |---|---|
  | `id` | the receipt's id, `rcpt_…` |
  | `operation` | what ran, `blog:blog_post:publish` |
  | `status` | `verified`, `failed`, `partial` or `unverified` |
  | `source` | who asked: `agent`, `system` (a workflow's step), `admin`, `api`, `job` |
  | `subject_id` | the id of the record it was about |
  | `stopped_at` | the name of the stage that stopped it, nil for none |

  A receipt with a stage a job or a screen has still to answer is not told yet: its late copy is,
  once nothing waits. A failed one is told at once, since nothing that comes late mends it. A copy
  told twice starts a trigger once: the event's id is the receipt's
  (`MishkaAutomation.Triggers.Events.event_id/2`).

  ## Loops

  A receipt of a change a run made carries where it came from (`meta/1`, kept on the core's receipt
  by `MishkaAutomation.Receipts.ToolReceipt`, then in the saved row, so a late stage of another node
  has it too), and the event hands it on as `meta.origin`. So a
  workflow whose own step made the receipt is not started by it, and a chain ends at the site's
  depth (`MishkaAutomation.Engine.Origin`).
  """

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.LastWrites
  alias MishkaAutomation.Receipts
  alias MishkaInstaller.Event.Hook

  @event MishkaAutomation.Events.receipt_finished()
  @fields ~w(id operation status source subject_id stopped_at)

  @doc "The event's name."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The names of the payload's fields, what a condition or a step may read."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc """
  Tells the receipts of `site_id` that have their answer, the attributes of each as it was saved, in
  a task of its own: a slow listener never holds the writer back.
  """
  @spec tell([map()], String.t()) :: :ok
  def tell(saved, site_id) do
    case Enum.filter(saved, &settled?/1) do
      [] ->
        :ok

      settled ->
        Task.Supervisor.start_child(LastWrites.tasks(), fn ->
          Enum.each(settled, &fire(&1, site_id))
        end)

        :ok
    end
  end

  defp fire(receipt, site_id) do
    Hook.call(@event, payload(receipt),
      meta: %{site_id: site_id, origin: Origin.from(receipt[:origin])}
    )
  end

  @doc """
  Whether nothing more can change the answer of `receipt` (the attributes of a saved one): it
  failed, or none of its stages waits.

      iex> alias MishkaAutomation.Receipts.Finished
      iex> Finished.settled?(%{status: "partial", stages: [%{"reason" => "pending"}]})
      false
      iex> Finished.settled?(%{status: "failed", stages: [%{"reason" => "pending"}]})
      true
  """
  @spec settled?(map()) :: boolean()
  def settled?(%{status: status}) when status in ["failed", :failed], do: true
  def settled?(%{stages: stages}), do: not Enum.any?(stages, &(&1["reason"] == "pending"))

  @doc "What the event hands of `receipt`, see the moduledoc."
  @spec payload(map()) :: map()
  def payload(receipt) do
    %{
      id: receipt.receipt_id,
      operation: receipt.operation,
      status: to_string(receipt.status),
      source: to_string(receipt.source),
      subject_id: receipt.subject_id,
      stopped_at: stopped_at(receipt)
    }
  end

  defp stopped_at(%{status: status}) when status in ["verified", :verified], do: nil

  defp stopped_at(%{stages: stages, required: required}) do
    case Receipts.stopped_at(stages, required) do
      nil -> nil
      stage -> stage["name"]
    end
  end

  @doc "The core's receipt `meta` that says which run a change came from, `%{}` for none."
  @spec meta(Origin.t() | nil) :: map()
  def meta(nil), do: %{}

  def meta(%{workflow_id: workflow_id, run_id: run_id, depth: depth}),
    do: %{origin_workflow_id: workflow_id, origin_run_id: run_id, origin_depth: depth}

  @doc "The origin `meta/1` wrote, read back from the public receipt `public`, nil for none."
  @spec origin(map()) :: Origin.t() | nil
  def origin(%{
        "meta" => %{"origin_workflow_id" => workflow_id, "origin_run_id" => run_id} = meta
      }),
      do: Origin.from(%{workflow_id: workflow_id, run_id: run_id, depth: meta["origin_depth"]})

  def origin(_public), do: nil
end
