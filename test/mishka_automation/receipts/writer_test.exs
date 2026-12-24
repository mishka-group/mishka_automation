# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.WriterTest do
  @moduledoc """
  The writer of agent receipts (#81): batches by rows and by time, one row per receipt however
  often it arrives, a late stage on the same row, nothing kept outside the public receipt, no
  receipt of a site without Automation, and a bounded mailbox while the writer is blocked. Each
  test starts its own writer and waits on its messages and telemetry, never on the clock.
  """
  use MishkaAutomation.Test.Case, async: true

  @moduletag :capture_log

  alias MishkaAutomation.Receipts.Writer
  alias MishkaAutomation.Test.Receipts, as: Fixture

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    %{site: site}
  end

  defp writer!(opts) do
    name = :"receipts_writer_#{System.unique_integer([:positive])}"
    pid = start_supervised!({Writer, Keyword.put(opts, :name, name)}, id: name)
    Ecto.Adapters.SQL.Sandbox.allow(MishkaAutomation.Repo, self(), pid)
    {name, pid}
  end

  defp watch(events) do
    :telemetry_test.attach_event_handlers(self(), events)
  end

  defp saved(id), do: MishkaAutomation.get_receipt(id, authorize?: false)

  test "a full batch of rows is saved at once, with its stages, and read by its id", %{site: site} do
    ref = watch([Writer.saved_event()])
    {name, _pid} = writer!(rows: 3, flush_ms: 60_000)
    receipts = for _ <- 1..3, do: Fixture.public(site.id)

    Enum.each(receipts, &assert(Writer.hand_over(&1, name) == :ok))

    assert_receive {[:mishka_cms, :automation_receipts, :saved], ^ref, %{count: 3},
                    %{writer: ^name, site_id: site_id}}

    assert site_id == site.id

    for public <- receipts do
      assert {:ok, row} = saved(public["id"])
      assert row.site_id == site.id
      assert row.status == :verified
      assert row.operation == public["operation"]
      assert row.required == public["required"]
      assert row.visibility == public["visibility"]
      assert Enum.map(row.stages, & &1["kind"]) == ~w(action_committed db_read_back)
      assert [%{"status" => "verified"}, %{"observed" => %{"status" => "published"}}] = row.stages
    end
  end

  test "a batch that is not full is saved when its time is up", %{site: site} do
    ref = watch([Writer.saved_event()])
    {name, _pid} = writer!(rows: 100, flush_ms: 1)
    public = Fixture.public(site.id)

    :ok = Writer.hand_over(public, name)

    assert_receive {[:mishka_cms, :automation_receipts, :saved], ^ref, %{count: 1},
                    %{writer: ^name, receipt_ids: [id]}}

    assert id == public["id"]
  end

  test "a receipt sent twice is one row, and a late stage updates that row", %{site: site} do
    {name, _pid} = writer!(rows: 100, flush_ms: 60_000)
    core = Fixture.receipt(site.id, ui: :pending)
    first = MishkaCmsCore.Agent.Receipt.to_public(core)

    :ok = Writer.hand_over(first, name)
    :ok = Writer.hand_over(first, name)
    assert %{saved: 1} = Writer.flush(name)

    :ok = Writer.hand_over(first, name)
    assert %{saved: 1} = Writer.flush(name)

    late = core |> Fixture.late_ui() |> MishkaCmsCore.Agent.Receipt.to_public()
    :ok = Writer.hand_over(late, name, :late)
    assert %{saved: 1} = Writer.flush(name)

    assert [row] = Ash.read!(MishkaAutomation.Receipt, tenant: site.id, authorize?: false)
    assert row.receipt_id == core.id

    assert %{"status" => "verified", "kind" => "ui_observed"} =
             Enum.find(row.stages, &(&1["kind"] == "ui_observed"))

    :ok = Writer.hand_over(first, name)
    assert %{saved: 1} = Writer.flush(name)

    assert {:ok, kept} = saved(core.id)

    assert Enum.find(kept.stages, &(&1["kind"] == "ui_observed"))["status"] == "verified",
           "an older copy that arrives last changes nothing"
  end

  test "two copies in one batch keep the newer evidence", %{site: site} do
    {name, _pid} = writer!(rows: 100, flush_ms: 60_000)
    core = Fixture.receipt(site.id, ui: :pending)
    late = core |> Fixture.late_ui() |> MishkaCmsCore.Agent.Receipt.to_public()

    :ok = Writer.hand_over(late, name, :late)
    :ok = Writer.hand_over(MishkaCmsCore.Agent.Receipt.to_public(core), name)
    assert %{saved: 1} = Writer.flush(name)

    assert {:ok, row} = saved(core.id)
    assert Enum.find(row.stages, &(&1["kind"] == "ui_observed"))["status"] == "verified"
  end

  test "nothing outside the public receipt is kept", %{site: site} do
    {name, _pid} = writer!(rows: 100, flush_ms: 60_000)

    public =
      site.id
      |> Fixture.public()
      |> Map.merge(%{"content" => "the secret body", "params" => %{"title" => "the secret body"}})
      |> Map.update!("stages", fn [stage | rest] ->
        [Map.put(stage, "body", "the secret body") | rest]
      end)

    :ok = Writer.hand_over(public, name)
    assert %{saved: 1} = Writer.flush(name)

    assert {:ok, row} = saved(public["id"])
    refute inspect(row) =~ "the secret body"
    assert Enum.all?(row.stages, &(not Map.has_key?(&1, "body")))
  end

  test "a receipt with no site, or of a site without Automation, is not saved", %{site: site} do
    {name, _pid} = writer!(rows: 100, flush_ms: 60_000)
    bare = create_site!()
    global = Fixture.public(nil)
    elsewhere = Fixture.public(bare.id)

    :ok = Writer.hand_over(global, name)
    :ok = Writer.hand_over(elsewhere, name)
    :ok = Writer.hand_over(Fixture.public(site.id), name)

    assert %{saved: 1, skipped: 2} = Writer.flush(name)
    assert {:error, _not_found} = saved(global["id"])
    assert {:error, _not_found} = saved(elsewhere["id"])
  end

  test "each saved receipt is broadcast on the site's events topic", %{site: site} do
    {name, _pid} = writer!(rows: 100, flush_ms: 60_000)
    [topic] = MishkaAutomation.Topics.events(site.id)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    public = Fixture.public(site.id)

    :ok = Writer.hand_over(public, name)
    assert %{saved: 1} = Writer.flush(name)

    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, payload: %{data: receipt}}
    assert receipt.receipt_id == public["id"]
  end

  test "with the writer blocked, the extra receipts are dropped and counted", %{site: site} do
    ref = watch([Writer.dropped_event()])
    {name, pid} = writer!(rows: 100, flush_ms: 60_000, mailbox: 50)
    public = Fixture.public(site.id)

    :ok = :sys.suspend(pid)

    outcomes = Enum.frequencies(for _ <- 1..10_000, do: Writer.hand_over(public, name))

    assert outcomes == %{ok: 50, dropped: 9_950}
    assert {:message_queue_len, 50} = Process.info(pid, :message_queue_len)
    assert Writer.dropped(name) == 9_950

    assert_receive {[:mishka_cms, :automation_receipts, :dropped], ^ref, %{count: 1},
                    %{writer: ^name, reason: :full}}

    :ok = :sys.resume(pid)
    assert %{saved: 1} = Writer.flush(name)
  end
end
