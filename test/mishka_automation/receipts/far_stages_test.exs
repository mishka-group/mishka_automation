# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.FarStagesTest do
  @moduledoc """
  Late evidence of another node (#85), with a real Oban job of a receipt this node's core never had:
  the saved row takes the stage with this node's name, a report that comes before its receipt waits
  for it, and one that never matches is dropped and counted.
  """
  # The jobs are heard by the node's own telemetry.
  use MishkaAutomation.Test.Case, async: false

  @moduletag :capture_log

  alias MishkaAutomation.Receipts.{Finished, Writer}
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Agent.Receipt.Stage

  defmodule Feed do
    @moduledoc "A job that ends as its arguments say."
    use Oban.Worker, queue: :automation, max_attempts: 2

    @impl Oban.Worker
    def perform(%{args: %{"ends" => "ok"}}), do: :ok
    def perform(%{args: %{"ends" => "cancel"}}), do: {:cancel, "no feed"}
    def perform(%{args: %{"ends" => "error"}}), do: {:error, "not yet"}
  end

  setup do
    site = create_site!()
    Fixture.install!(site.id)
    ref = :telemetry_test.attach_event_handlers(self(), [Writer.dropped_event()])
    %{site: site, ref: ref}
  end

  defp writer!(opts \\ []) do
    name = :"far_writer_#{System.unique_integer([:positive])}"
    opts = Keyword.merge([name: name, rows: 100, flush_ms: 60_000, far_jobs: true], opts)
    pid = start_supervised!({Writer, opts}, id: name)
    Ecto.Adapters.SQL.Sandbox.allow(MishkaAutomation.Repo, self(), pid)
    name
  end

  # A receipt another node made, whose feed job has not run yet.
  defp waiting(site) do
    receipt = Fixture.receipt(site.id, node: :one@host, required: [:db_read_back, :job_done])

    feed =
      Stage.new(
        %{kind: :job_done, name: :job_done, layer: :app, key: inspect(Feed)},
        {:unverified, :pending}
      )

    stages = receipt.stages ++ [feed]
    required = receipt.required
    status = MishkaCmsCore.Agent.Receipt.status(stages, required)
    MishkaCmsCore.Agent.Receipt.to_public(%{receipt | stages: stages, status: status})
  end

  defp run!(id, ends),
    do: perform_job(Feed, %{"ends" => ends}, meta: %{"receipt_id" => id})

  defp perform_job(worker, args, opts) do
    {:ok, job} = args |> worker.new(opts) |> Oban.insert()
    Oban.drain_queue(queue: :automation, with_limit: 1)
    job
  end

  defp saved!(public), do: MishkaAutomation.get_receipt!(public["id"], authorize?: false)

  defp feed(row), do: Enum.find(row.stages, &(&1["kind"] == "job_done"))

  test "a job that ended on this node reaches the receipt of another", ctx do
    name = writer!()
    public = waiting(ctx.site)
    Writer.hand_over(public, name)
    assert %{saved: 1} = Writer.flush(name)
    assert %{status: :partial} = saved!(public)

    run!(public["id"], "ok")
    assert %{saved: 1} = Writer.flush(name)

    row = saved!(public)
    assert row.status == :verified
    assert %{"status" => "verified", "node" => seen_on} = feed(row)
    assert seen_on == to_string(node())
    assert row.node == "one@host"
    refute inspect(MishkaAutomation.Receipts.public(row)) =~ seen_on
  end

  test "a page of this node that saw the change reaches it too, a job's news is told once", ctx do
    name = writer!()
    spec = %{kind: :ui_observed, name: :ui_observed, layer: :ui, key: "table"}
    receipt = Fixture.receipt(ctx.site.id, node: :one@host, required: [:ui_observed])
    stages = receipt.stages ++ [Stage.new(spec, {:unverified, :pending})]
    status = MishkaCmsCore.Agent.Receipt.status(stages, receipt.required)
    public = MishkaCmsCore.Agent.Receipt.to_public(%{receipt | stages: stages, status: status})
    Writer.hand_over(public, name)
    Writer.flush(name)

    # As the core sends it on a node that does not keep the receipt.
    tell = fn stage ->
      :telemetry.execute(
        [:mishka_cms, :agent, :receipt, :late_elsewhere],
        %{system_time: System.system_time()},
        %{id: public["id"], node: node(), stage: Stage.to_public(stage)}
      )
    end

    tell.(Stage.new(%{spec | kind: :job_done, name: :job_done}, {:error, :discard, %{}}))
    tell.(Stage.new(spec, {:ok, %{view: "Table"}}))
    assert %{saved: 1} = Writer.flush(name)
    row = saved!(public)
    assert row.status == :verified
    assert %{"status" => "verified"} = Enum.find(row.stages, &(&1["kind"] == "ui_observed"))
    refute feed(row)
  end

  test "an attempt that is tried again says nothing, a cancelled job fails the stage", ctx do
    name = writer!()
    public = waiting(ctx.site)
    Writer.hand_over(public, name)

    run!(public["id"], "error")
    Writer.flush(name)
    assert %{"status" => "unverified"} = feed(saved!(public))

    run!(public["id"], "cancel")
    Writer.flush(name)
    assert %{"status" => "failed", "reason" => "cancelled"} = feed(saved!(public))

    run!(public["id"], "ok")
    Writer.flush(name)
    assert %{status: :failed} = saved!(public)
  end

  test "a report that comes before its receipt is saved waits for it", ctx do
    name = writer!()
    public = waiting(ctx.site)
    run!(public["id"], "ok")
    assert %{saved: 0} = Writer.flush(name)

    Writer.hand_over(public, name)
    Writer.flush(name)
    send(name, :retry)
    Writer.flush(name)
    assert %{status: :verified} = saved!(public)
    refute_received {[:mishka_cms, :automation_receipts, :dropped], _ref, _count, _meta}
  end

  test "one that never matches is dropped and counted when its time is up", ctx do
    name = writer!(wait_ms: 0)
    run!("rcpt_nobodyhasthis", "ok")
    Writer.flush(name)

    assert_receive {[:mishka_cms, :automation_receipts, :dropped], ref, %{count: 1},
                    %{writer: ^name, reason: :unmatched}}

    assert ref == ctx.ref
    assert Writer.dropped(name) == 1
  end

  test "the far answer settles the receipt, told with the run its change came from", ctx do
    name = writer!()
    origin = %{workflow_id: Ecto.UUID.generate(), run_id: Ecto.UUID.generate(), depth: 1}
    meta = Map.new(Finished.meta(origin), fn {key, value} -> {to_string(key), value} end)
    public = Map.put(waiting(ctx.site), "meta", meta)
    Writer.hand_over(public, name)
    Writer.flush(name)
    refute Finished.settled?(saved!(public))

    run!(public["id"], "ok")
    Writer.flush(name)
    row = saved!(public)
    assert Finished.settled?(row)
    assert MishkaAutomation.Engine.Origin.from(row.origin) == origin
  end

  test "a newer copy that still waits takes nothing back", ctx do
    name = writer!()
    public = waiting(ctx.site)
    Writer.hand_over(public, name)
    Writer.flush(name)
    run!(public["id"], "ok")
    Writer.flush(name)

    Writer.hand_over(public, name, :late)
    Writer.flush(name)
    assert %{status: :verified} = saved!(public)
  end

  test "a batch with no late evidence reads nothing", ctx do
    name = writer!()
    test = self()
    handler = "far-queries-#{inspect(make_ref())}"
    pid = Process.whereis(name)

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      fn _event, _measurements, meta, _config ->
        if self() == pid, do: send(test, {:query, meta.query})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
    Writer.hand_over(waiting(ctx.site), name)
    Writer.flush(name)
    assert_received {:query, "INSERT INTO \"mishka_automation_receipts\"" <> _rest}
    refute_received {:query, "SELECT" <> _rest}
  end
end
