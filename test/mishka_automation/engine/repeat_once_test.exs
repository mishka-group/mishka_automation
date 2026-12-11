# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.RepeatOnceTest do
  @moduledoc """
  An HTTP step whose receiver ignores its key (`receiver: "ignores"`, `repeat: :unsafe`) is tried
  once: a call that ends uncertain (its process killed after the request left) follows the
  step's `error` path and opens no retry. One whose receiver honours the key is tried again with
  the same key, and the receiver keeps one result.
  """
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.StepType

  @url "http://93.184.215.14/orders"

  setup :set_req_test_to_shared
  setup :automation_site

  defp workflow!(ctx, receiver) do
    draft = %{
      "meta" => %{"name" => "Order"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "G"}, %{"key" => "h", "name" => "H"}],
      "steps" => [
        %{
          "id" => "order",
          "group" => "g",
          "type" => "http",
          "name" => "Order",
          "settings" => %{"url" => @url, "method" => "POST", "receiver" => receiver},
          "retry" => %{"max_attempts" => 3, "backoff_seconds" => 1}
        },
        %{
          "id" => "after",
          "group" => "h",
          "type" => "flow.log",
          "name" => "After",
          "settings" => %{"message" => "It went wrong"}
        }
      ],
      "pipes" => [%{"from" => "g", "to" => "h", "kind" => "failure", "on" => "error"}]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
    |> at_level!(4)
  end

  test "a POST's repeat follows what its receiver does with the key" do
    post = fn receiver ->
      %{"type" => "http", "settings" => %{"method" => "POST", "receiver" => receiver}}
    end

    assert StepType.repeat(post.("unknown")) == :keyed
    assert StepType.repeat(post.("honours")) == :keyed
    assert StepType.repeat(post.("ignores")) == :unsafe

    assert StepType.repeat(%{"type" => "http", "settings" => %{"receiver" => "ignores"}}) ==
             :harmless
  end

  @tag :capture_log
  test "a step whose receiver ignores its key is called once, and its error path is taken",
       ctx do
    test = self()

    stub_net(fn conn ->
      send(test, {:called, Plug.Conn.get_req_header(conn, "idempotency-key")})
      Process.exit(self(), :kill)
    end)

    run = start_run!(%{workflow_id: workflow!(ctx, "ignores").id}, opts(ctx))
    drain(scheduled: true)

    assert_received {:called, [_key]}
    refute_received {:called, _key}

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    assert [] = Enum.filter(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))

    assert [%{step_id: "order", state: :failed}, %{step_id: "after", state: :succeeded}] =
             step_runs(run, opts(ctx))
  end

  @tag :capture_log
  test "a step whose receiver honours its key is tried again, and the receiver keeps one result",
       ctx do
    test = self()
    kept = :ets.new(:kept, [:public, :set])

    stub_net(fn conn ->
      [key] = Plug.Conn.get_req_header(conn, "idempotency-key")
      send(test, {:called, key})

      case :ets.insert_new(kept, {key, %{"order" => 1}}) do
        true -> Process.exit(self(), :kill)
        false -> Req.Test.json(conn, :ets.lookup_element(kept, key, 2))
      end
    end)

    run = start_run!(%{workflow_id: workflow!(ctx, "honours").id}, opts(ctx))
    drain()

    assert_received {:called, key}
    [wait] = Enum.filter(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))
    assert wait.purpose == :retry

    wait
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()

    assert_received {:called, ^key}
    assert :ets.info(kept, :size) == 1
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded

    assert [%{attempt: 1, state: :failed}, %{attempt: 2, state: :succeeded} | _after] =
             step_runs(run, opts(ctx))
  end
end
