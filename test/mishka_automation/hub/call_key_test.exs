# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallKeyTest do
  @moduledoc """
  A hub call with a key (#273, `MishkaAutomation.Hub.Claims`): a second call under it answers the
  first one's result and runs nothing; one that was started and never ended is refused as
  uncertain; the key stands for one person, tool and input on one site; a read takes no claim;
  and an old claim is forgotten.
  """
  # The test's tools are plugins on global events.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Call, Error}
  alias MishkaAutomation.{HubCall, HubClaim, HubServer, Project}
  alias MishkaAutomation.Test.Hooks.HubOperations
  alias MishkaAutomation.Test.{Memory, OutsideServer}
  alias MishkaCmsCore.Agent.Operation

  @create "hub_test:project:create"
  @read "hub_test:project:read"
  @claims "mishka_automation_hub_claims"

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    people!(["admin:dashboard:automation:*"])
  end

  defp by(user, site), do: caller(user, site.id, read_only: false)

  defp make(caller, key, name \\ "Launch"),
    do: Call.run(caller, @create, %{"input" => %{"name" => name}}, asked: true, key: key)

  defp projects(site), do: Ash.read!(Project, tenant: site.id, authorize?: false)
  defp claims(site), do: Ash.read!(HubClaim, tenant: site.id, authorize?: false)

  defp rows(site) do
    HubCall
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: site.id, authorize?: false)
    |> Enum.map(&{&1.outcome, &1.reason})
  end

  # What a node that stopped in the call leaves: the claim started, no end written.
  defp stopped!(site, key) do
    [claim] = Enum.filter(claims(site), &(&1.key == key))
    Ash.Seed.update!(claim, %{state: :started, outcome: nil, result: nil})
  end

  test "the same key twice, as a site admin and as a master, makes one record and answers it again",
       ctx do
    for {user, key} <- [{ctx.admin, "one"}, {ctx.master, "two"}] do
      calls = watch_telemetry([Call.event() ++ [:stop]])
      event = Call.event() ++ [:stop]

      assert {:ok, %{"id" => id} = first} = user |> by(ctx.site) |> make(key, key)
      assert {:ok, ^first} = user |> by(ctx.site) |> make(key, key)

      assert [%{id: ^id}] = Enum.filter(projects(ctx.site), &(&1.name == key))
      assert_receive {^event, ^calls, _took, %{outcome: :ok, repeat: :none}}
      assert_receive {^event, ^calls, _took, %{outcome: :ok, repeat: :same_key}}
    end

    assert [{:ok, nil}, {:ok, "same_key"}, {:ok, nil}, {:ok, "same_key"}] = rows(ctx.site)
  end

  test "a call that was started and never ended is refused as uncertain, and runs nothing", ctx do
    admin = by(ctx.admin, ctx.site)
    assert {:ok, _made} = make(admin, "one")
    stopped!(ctx.site, "one")

    assert {:refused, {:uncertain, sentence}} = refused = make(admin, "one")
    assert sentence =~ "may have run"
    assert %{"errors" => [%{"code" => "uncertain"}]} = Error.of(refused)
    assert [_one] = projects(ctx.site)

    assert [_first, %{outcome: :refused, reason: "uncertain"} = row] =
             HubCall
             |> Ash.Query.sort(inserted_at: :asc)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert HubCall.refusal(row) == sentence
  end

  test "a key used for another input, tool or person is refused and tells nothing of the first call",
       ctx do
    admin = by(ctx.admin, ctx.site)
    assert {:ok, %{"id" => id}} = make(admin, "one")

    others = [
      make(admin, "one", "Another"),
      Call.run(admin, "hub_test:project:destroy", %{"id" => id}, asked: true, key: "one"),
      ctx.master |> by(ctx.site) |> make("one")
    ]

    for {:refused, {:invalid, sentence, table}} <- others do
      assert %{"errors" => [%{"code" => "key_reused"}]} = table
      refute sentence =~ id
      refute sentence =~ "Launch"
    end

    assert length(others) == 3
    assert [%{id: ^id}] = projects(ctx.site)
    assert [{:ok, nil} | refused] = rows(ctx.site)
    assert refused == List.duplicate({:refused, "key_reused"}, 3)
  end

  test "the same key on another site is that site's own call", ctx do
    assert {:ok, %{"id" => here}} = ctx.master |> by(ctx.site) |> make("one")
    assert {:ok, %{"id" => there}} = ctx.master |> by(ctx.other) |> make("one")
    assert here != there
    assert {[_here], [_there]} = {projects(ctx.site), projects(ctx.other)}
  end

  test "a caller who may no longer use the tool is refused as before, whatever the key holds",
       ctx do
    assert {:ok, _made} = ctx.admin |> by(ctx.site) |> make("one")
    read_only = caller(ctx.admin, ctx.site.id, read_only: true)
    assert {:refused, :not_found} = make(read_only, "one")
  end

  test "a failed call answers its failure again", ctx do
    admin = by(ctx.admin, ctx.site)
    assert {:failed, sentence} = make(admin, "one", "")
    assert {:failed, ^sentence} = make(admin, "one", "")
    assert [{:failed, "required"}, {:failed, "same_key"}] = rows(ctx.site)
    assert projects(ctx.site) == []
  end

  test "a call refused as it ran leaves its key free", ctx do
    claim = fn ->
      {:ok, claim} =
        ctx.admin
        |> by(ctx.site)
        |> MishkaAutomation.Hub.Claims.start(%{name: @create}, %{}, "one")

      claim
    end

    :ok = MishkaAutomation.Hub.Claims.finish(claim.(), {:refused, :not_found})
    assert %HubClaim{state: :started} = claim.()
  end

  test "an answer too long to keep says the call ran, with its record's id", ctx do
    admin = by(ctx.admin, ctx.site)
    tool = %{name: @create}
    long = %{"id" => "p1", "made" => ["Made."], "text" => String.duplicate("a", 70_000)}
    {:ok, claim} = MishkaAutomation.Hub.Claims.start(admin, tool, %{}, "one")
    :ok = MishkaAutomation.Hub.Claims.finish(claim, {:ok, long})

    assert {:done, {:ok, %{"id" => "p1", "made" => ["Made."]} = kept}} =
             MishkaAutomation.Hub.Claims.start(admin, tool, %{}, "one")

    refute Map.has_key?(kept, "text")
  end

  test "the kept answer is sealed in the database", ctx do
    assert {:ok, _made} = ctx.admin |> by(ctx.site) |> make("one", "A secret launch")
    assert [%{result: sealed}] = claims(ctx.site)
    refute sealed =~ "secret launch"
  end

  test "a read, a call with no key and a keyed change cost no, no and two claim queries", ctx do
    admin = by(ctx.admin, ctx.site)

    count = fn fun ->
      fun |> Memory.queries_anywhere() |> elem(1) |> Enum.count(&(&1 == @claims))
    end

    assert 0 == count.(fn -> {:ok, _} = Call.run(admin, @read, %{}, key: "read") end)
    assert 0 == count.(fn -> {:ok, _} = Call.run(admin, @read, %{}, key: "read") end)
    assert 0 == count.(fn -> {:ok, _} = make(admin, nil, "No key") end)
    assert 2 == count.(fn -> {:ok, _} = make(admin, "one") end)
    # The skipped insert, and the read of the row that holds the key.
    assert 2 == count.(fn -> {:ok, _} = make(admin, "one") end)
    assert [%{key: "one"}] = claims(ctx.site)
  end

  test "a claim older than its days is forgotten by the nightly job, a newer one stays", ctx do
    admin = by(ctx.admin, ctx.site)
    assert {:ok, _made} = make(admin, "old", "Old")
    assert {:ok, _made} = make(admin, "new", "New")

    MishkaAutomation.Repo.query!(
      "UPDATE #{@claims} SET inserted_at = now() - make_interval(days => $1) WHERE key = 'old'",
      [HubClaim.keep_days() + 1]
    )

    AshOban.Test.schedule_and_run_triggers({HubClaim, :forget}, with_recursion: true)
    assert [%{key: "new"}] = claims(ctx.site)
  end

  describe "a tool of an outside server" do
    setup ctx do
      outside =
        OutsideServer.start!(
          tools: [OutsideServer.tool("close_issue")],
          answer: fn "close_issue", _args, _headers -> {:error, "The tracker is down."} end
        )

      server =
        HubServer
        |> Ash.Changeset.for_create(
          :add,
          %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      server
      |> Ash.Changeset.for_update(:check, %{},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.update!()

      %{port: outside.port}
    end

    defp close(ctx) do
      ctx.admin
      |> by(ctx.site)
      |> Call.run("outside:issues:close_issue", %{}, asked: true, key: "one")
    end

    test "is called once: its failure is answered again, and a call that never ended is not made again",
         ctx do
      port = ctx.port
      assert {:ok, %{"answer" => %{"error" => true}} = said} = close(ctx)
      assert {:ok, ^said} = close(ctx)
      stopped!(ctx.site, "one")
      assert {:refused, {:uncertain, _sentence}} = close(ctx)

      assert_receive {:outside_server, ^port, %{method: "tools/call"}}
      refute_received {:outside_server, ^port, %{method: "tools/call"}}
    end
  end
end
