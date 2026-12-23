# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.FinishedTest do
  @moduledoc "The payload and the origin of the event a finished receipt fires, without a database."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Receipts.Finished
  alias MishkaAutomation.Test.Receipts, as: Fixture

  doctest Finished

  test "its payload holds ids, statuses and names, never evidence" do
    site_id = Ecto.UUID.generate()
    public = Fixture.public(site_id, failed: true)

    receipt = %{
      receipt_id: public["id"],
      operation: public["operation"],
      status: public["status"]
    }

    payload =
      receipt
      |> Map.merge(%{source: public["source"], subject_id: public["subject_id"]})
      |> Map.merge(%{stages: public["stages"], required: public["required"]})
      |> Finished.payload()

    assert payload.stopped_at == "db_read_back"

    assert payload |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort() ==
             Enum.sort(Finished.fields())

    refute inspect(payload) =~ "draft"
  end

  test "the origin a receipt keeps is read back, and never leaves with it" do
    origin = %{workflow_id: Ecto.UUID.generate(), run_id: Ecto.UUID.generate(), depth: 2}
    receipt = %{Fixture.receipt(nil) | meta: Finished.meta(origin)}
    public = MishkaCmsCore.Agent.Receipt.to_public(receipt)

    assert Finished.origin(public) == origin
    refute JSON.encode!(Receipts.public(receipt)) =~ origin.run_id
    assert Finished.origin(Fixture.public(nil)) == nil
    assert Finished.meta(nil) == %{}
  end
end
