# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ReceiptAssertions do
  @moduledoc """
  Agent receipts in a test of Automation or of an extension that declares operations on
  `"agent:operations"` (#86): what the CMS itself verified of a change, not what the tool answered.

      defmodule MyShop.PublishTest do
        use MishkaAutomation.Test.Case, async: false

        import MishkaAutomation.Test.ReceiptAssertions

        setup :keep_receipts

        test "a publish is read back from the database", ctx do
          publish!(ctx.product)

          assert_receipt "my_shop:product:publish",
            status: :verified,
            stages: [db_read_back: :verified],
            subject_id: ctx.product.id
        end
      end

  `keep_receipts/0`, or `/1` as a `setup`, turns receipts on until the test ends and lets the test
  hear the ones its own process makes, or a process it started (a task, a LiveView, a job drained in
  the test). `with_receipts/1` does so for one function and answers what was made in it.

  The switch is the node's ("Keep agent receipts"), so such a test is `async: false`. Receipts are
  read from the core's memory: the writer that saves them need not run. Every wait is for the core's
  own event, for as long as ExUnit waits for a message. Nothing here makes or changes a receipt.
  """

  import ExUnit.Assertions

  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Receipts.Terminal
  alias MishkaCmsCore.Agent.Receipt
  alias MishkaCmsCore.Agent.Receipts, as: CoreReceipts

  @finished [:mishka_cms, :agent, :receipt, :stop]
  @late [:mishka_cms, :agent, :receipt, :late]
  @heard {__MODULE__, :heard}

  @doc "Turns receipts on until the test ends and hears those the test makes; also a `setup`."
  @spec keep_receipts(map()) :: :ok
  def keep_receipts(_context \\ %{}) do
    stop = listen()
    ExUnit.Callbacks.on_exit(stop)
    :ok
  end

  @doc """
  Runs `fun` with receipts on and answers `{answer, receipts}`: what it answered and the receipts
  made in it, the oldest first. The switch is put back after it.
  """
  @spec with_receipts((-> answer)) :: {answer, [Receipt.t()]} when answer: term()
  def with_receipts(fun) do
    before = heard()
    stop = listen()

    try do
      answer = fun.()
      {answer, Enum.map(heard() -- before, &CoreReceipts.get_unchecked/1)}
    after
      stop.()
    end
  end

  # Hears the receipts of the test's own processes; answers what ends it.
  defp listen do
    {id, on?, test} = {"receipts-#{inspect(make_ref())}", CoreReceipts.on?(), self()}
    :telemetry.attach_many(id, [@finished, @late], &__MODULE__.heard/4, test)
    CoreReceipts.switch(true)

    fn ->
      :telemetry.detach(id)
      CoreReceipts.switch(on?)
    end
  end

  @doc false
  def heard(@late, _measurements, %{id: id}, test), do: send(test, {__MODULE__, id})

  def heard(@finished, _measurements, %{id: id}, test) do
    if test in [self() | Process.get(:"$callers", [])], do: send(test, {__MODULE__, id})
  end

  # The ids heard so far, in the order they came, kept for the next assertion.
  defp heard do
    receive do
      {__MODULE__, id} -> keep(id)
    after
      0 -> Process.get(@heard, [])
    end
    |> case do
      {:kept, _id} -> heard()
      ids -> ids
    end
  end

  defp keep(id) do
    Process.put(@heard, Enum.uniq(Process.get(@heard, []) ++ [id]))
    {:kept, id}
  end

  @doc """
  Waits for a receipt of `operation` the test made and answers it. `opts` narrow it: `:status`,
  `:stages` (a keyword list of a stage's name or kind and its status), `:subject_id` and `:site_id`.
  It fails with the newest receipt of the operation in words when none is like that.
  """
  @spec assert_receipt(String.t(), keyword()) :: Receipt.t()
  def assert_receipt(operation, opts \\ []) do
    found = Enum.find(of(operation), &like?(&1, opts))
    found || awaited(operation, opts, deadline(:assert_receive_timeout))
  end

  defp awaited(operation, opts, deadline) do
    case next(operation, deadline) do
      nil ->
        flunk(missing(operation, opts))

      receipt ->
        if like?(receipt, opts), do: receipt, else: awaited(operation, opts, deadline)
    end
  end

  @doc "Checks that the test made no receipt of `operation` like `opts` (`assert_receipt/2`), and makes none now."
  @spec refute_receipt(String.t(), keyword()) :: :ok
  def refute_receipt(operation, opts \\ []) do
    found = Enum.find(of(operation), &like?(&1, opts))
    refused(found || unwanted(operation, opts, deadline(:refute_receive_timeout)))
  end

  defp unwanted(operation, opts, deadline) do
    case next(operation, deadline) do
      nil -> nil
      receipt -> if like?(receipt, opts), do: receipt, else: unwanted(operation, opts, deadline)
    end
  end

  defp refused(nil), do: :ok
  defp refused(receipt), do: flunk("There is a receipt it must not make:\n\n" <> words(receipt))

  defp of(operation) do
    for id <- heard(),
        %{operation: ^operation} = receipt <- [CoreReceipts.get_unchecked(id)],
        do: receipt
  end

  # The next receipt of `operation` heard before `deadline`, nil for none.
  defp next(operation, deadline) do
    receive do
      {__MODULE__, id} ->
        keep(id)

        case CoreReceipts.get_unchecked(id) do
          %{operation: ^operation} = receipt -> receipt
          _another -> next(operation, deadline)
        end
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> nil
    end
  end

  defp deadline(setting),
    do: System.monotonic_time(:millisecond) + Application.fetch_env!(:ex_unit, setting)

  defp like?(receipt, opts), do: Enum.all?(opts, &matches?(receipt, &1))

  defp matches?(receipt, {:stages, stages}) do
    Enum.all?(stages, fn {kind, status} ->
      match?(%{status: ^status}, receipt_stage(receipt, kind))
    end)
  end

  defp matches?(receipt, {key, value}) when key in [:status, :subject_id, :site_id],
    do: Map.fetch!(receipt, key) == value

  defp matches?(_receipt, {key, _value}),
    do: raise(ArgumentError, "a receipt is not asserted by #{inspect(key)}")

  @doc "The stage of `receipt` with this name, else the first of this kind, else nil."
  @spec receipt_stage(Receipt.t(), atom()) :: Receipt.Stage.t() | nil
  def receipt_stage(receipt, kind) do
    Enum.find(receipt.stages, &(&1.name == kind)) || Enum.find(receipt.stages, &(&1.kind == kind))
  end

  defp missing(operation, opts) do
    asked = if opts == [], do: "", else: " with #{inspect(opts)}"

    case operation |> of() |> List.last() do
      nil -> "No receipt of #{operation}#{asked} came. #{others()}"
      receipt -> "No receipt of #{operation}#{asked} came. The newest is:\n\n" <> words(receipt)
    end
  end

  defp others do
    case for id <- heard(),
             %{operation: name} <- [CoreReceipts.get_unchecked(id)],
             uniq: true,
             do: name do
      [] ->
        "The test made no receipt: is the operation declared on \"agent:operations\", and `keep_receipts/0` called before it?"

      names ->
        "There are receipts of: #{Enum.join(names, ", ")}."
    end
  end

  defp words(receipt), do: receipt |> Receipts.public() |> Terminal.words()
end
