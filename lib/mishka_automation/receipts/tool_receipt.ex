# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.ToolReceipt do
  @moduledoc """
  Runs a tool's action so that the CMS core keeps a receipt of it (#341): what the CMS itself
  verified of the change, whatever the action answered. A workflow's tool step
  (`MishkaAutomation.Tools.Run`) and the hub's door (`MishkaAutomation.Hub.Call`) run every change
  of a tool through it.

  A receipt is kept when the site's CMS keeps them ("Keep agent receipts",
  `MishkaCmsCore.Agent.Receipts.on?/0`) and an installed extension declares the tool as an operation
  on `agent:operations` (`MishkaCmsCore.Agent.Operation`): only a declaration says which stages prove
  it. With receipts off, for a tool with no declaration, and for a read, the action runs as it is:
  one read of a persistent term, no query, no receipt.

  The core's receipt never changes what the action answers, so a step or a call that went well
  stays well when the row could not be read back; its receipt says so.

  The receipt keeps which run the change came from (`MishkaAutomation.Receipts.Finished.meta/1`),
  read from the call's Ash context, for the event it fires and for nobody's eyes.

  `summary/2` is what an agent is told of a receipt beside the tool's answer: its id, its status and
  the stage that stopped it, only for a reader the core lets read it.
  """

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Receipts.Finished
  alias MishkaCmsCore.Agent.{Operation, Receipts}

  @ran {__MODULE__, :ran}

  @typedoc "The id of the receipt that was kept, nil for none."
  @type id :: String.t() | nil

  @doc """
  Runs the create, update or destroy of `changeset` for the tool `name` with the Ash options `opts`,
  and answers what the action did with the receipt's id. `source` is who asks, as the core names it
  (`:system` for a workflow's step, `:agent` for an agent's call).
  """
  @spec change(String.t(), Ash.Changeset.t(), keyword(), atom()) ::
          {{:ok, term()} | {:error, term()}, id()}
  def change(name, changeset, opts, source) do
    case declared(name) do
      nil ->
        {run(changeset, opts), nil}

      operation ->
        given = Keyword.merge(opts, source: source, meta: meta(opts[:context]))
        {outcome, value, receipt} = Receipts.run(operation, changeset, given)

        {{outcome, value}, id(receipt)}
    end
  end

  defp run(%{action_type: :create} = changeset, opts), do: Ash.create(changeset, opts)
  defp run(%{action_type: :update} = changeset, opts), do: Ash.update(changeset, opts)

  defp run(%{action_type: :destroy} = changeset, opts),
    do: Ash.destroy(changeset, Keyword.put(opts, :return_destroyed?, true))

  @doc """
  Runs `work` for the tool `name` when it is no changeset of ours, and answers what it answered with
  the receipt's id. `work` is handed the shared context its action takes (`%{receipt_id: id}`, empty
  with no receipt), so the core's broadcast stage finds the change it made. `evidence` reads what
  `work` answered as the core does: `:ok`, `{:ok, record}` or `{:error, reason}`.

  `opts` are the core's (`MishkaCmsCore.Agent.Receipts.track/3`): `:actor`, `:site_id`,
  `:subject_id`, `:resource`, `:action` and `:source`; and `:context`, the Ash context of the call.
  """
  @spec track(String.t(), keyword(), (map() -> answer), (answer -> term())) :: {answer, id()}
        when answer: term()
  def track(name, opts, work, evidence \\ & &1) do
    case declared(name) do
      nil ->
        {work.(%{}), nil}

      operation ->
        {context, opts} = Keyword.pop(opts, :context)
        opts = Keyword.put(opts, :meta, meta(context))

        {_evidence, receipt} =
          Receipts.track(operation, opts, fn id ->
            ran = work.(shared(id))
            Process.put(@ran, ran)
            evidence.(ran)
          end)

        {Process.delete(@ran), id(receipt)}
    end
  end

  # The run the change came from, so the event of its receipt does not start that workflow again.
  defp meta(context), do: context |> Origin.of_context() |> Finished.meta()

  defp shared(nil), do: %{}
  defp shared(id), do: %{receipt_id: id}

  defp declared(name), do: if(Receipts.on?(), do: Operation.lookup(name))

  defp id(%{id: id}), do: id
  defp id(nil), do: nil

  @doc """
  The receipt `id` as an agent acting as `reader` reads it: `%{"id" => …, "status" => "verified"}`,
  with the name of the stage that stopped it under `"stopped_at"` when it is not verified. nil with
  no receipt, and for a reader the core does not let read it. From the core's memory, no query.
  """
  @spec summary(id(), map() | nil) :: map() | nil
  def summary(nil, _reader), do: nil

  def summary(id, reader) do
    case Receipts.get(id, reader) do
      {:ok, receipt} ->
        %{"id" => id, "status" => to_string(receipt.status)}
        |> Map.merge(stopped(receipt))

      {:error, :not_found} ->
        nil
    end
  end

  defp stopped(%{status: :verified}), do: %{}

  defp stopped(%{stages: stages, required: required}) do
    case MishkaAutomation.Receipts.stopped_at(stages, required) do
      nil -> %{}
      stage -> %{"stopped_at" => to_string(stage.name)}
    end
  end

  @doc """
  The receipt id the hub's `answer` tells (`summary/2`), nil when it tells none: a tool may answer a
  `"receipt"` of its own.

      iex> MishkaAutomation.Receipts.ToolReceipt.told(%{"receipt" => %{"id" => "rcpt_1"}})
      "rcpt_1"
      iex> MishkaAutomation.Receipts.ToolReceipt.told(%{"receipt" => "No. 12"})
      nil
  """
  @spec told(map()) :: id()
  def told(%{"receipt" => %{"id" => "rcpt_" <> _rest = id}}), do: id
  def told(_answer), do: nil
end
