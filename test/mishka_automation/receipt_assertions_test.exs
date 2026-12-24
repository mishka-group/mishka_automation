# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ReceiptAssertionsTest do
  @moduledoc """
  The receipt assertions another extension uses (#86): a change that landed, one the database moved,
  the words of a failure, a late stage, and who is heard.
  """

  # The core's receipts switch is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.ReceiptAssertions

  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Agent.Receipts
  alias MishkaCmsCore.Runtime.Redirect

  @create "runtime:redirect:create"

  setup do
    %{site: create_site!()}
  end

  defp send_on!(ctx, from) do
    changeset =
      Ash.Changeset.for_create(Redirect, :create, %{from_path: from, to: "/new"},
        tenant: ctx.site.id,
        authorize?: false
      )

    {:ok, redirect, _receipt} = Receipts.run(@create, changeset, authorize?: false)
    redirect
  end

  describe "with receipts kept for the test" do
    setup :keep_receipts

    test "a change is asserted by its status, its stages and its record, more than once", ctx do
      redirect = send_on!(ctx, "/old")

      receipt =
        assert_receipt(@create, status: :verified, stages: [db_read_back: :verified])

      assert receipt.subject_id == redirect.id
      assert_receipt(@create, subject_id: redirect.id, site_id: ctx.site.id)
      assert %{status: :verified} = receipt_stage(receipt, :action_committed)
      assert receipt_stage(receipt, :job_done) == nil
      refute_receipt(@create, status: :failed)
      refute_receipt("runtime:redirect:update")
    end

    test "one the database did not keep fails in words", ctx do
      Fixture.move_new_redirects!()
      send_on!(ctx, "/old")

      assert_receipt(@create, status: :failed, stages: [db_read_back: :failed])

      error =
        assert_raise ExUnit.AssertionError, fn -> assert_receipt(@create, status: :verified) end

      assert error.message =~ "No receipt of #{@create} with [status: :verified] came."
      assert error.message =~ "#{@create}: Failed"
      assert error.message =~ "Read back from the database"

      error = assert_raise ExUnit.AssertionError, fn -> refute_receipt(@create) end
      assert error.message =~ "There is a receipt it must not make"
    end

    test "an operation that made none says what was made", ctx do
      error = assert_raise ExUnit.AssertionError, fn -> assert_receipt(@create) end
      assert error.message =~ "The test made no receipt"

      send_on!(ctx, "/old")
      error = assert_raise ExUnit.AssertionError, fn -> assert_receipt("shop:order:pay") end
      assert error.message =~ "There are receipts of: #{@create}."
    end

    test "one a task of the test made is heard, one of a stranger is not", ctx do
      fn -> send_on!(ctx, "/task") end |> Task.async() |> Task.await()
      assert_receipt(@create, status: :verified)

      test = self()

      pid =
        spawn(fn ->
          Receipts.track("a:stranger:act", [site_id: ctx.site.id], fn _id -> {:ok, nil} end)
          send(test, :acted)
        end)

      assert_receive :acted
      assert is_pid(pid)
      refute_receipt("a:stranger:act")
    end
  end

  test "with_receipts turns them on for one function and answers what was made in it", ctx do
    assert {%Redirect{} = redirect, [receipt]} = with_receipts(fn -> send_on!(ctx, "/old") end)
    assert {receipt.operation, receipt.subject_id} == {@create, redirect.id}
    refute Receipts.on?()
  end
end
