# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.MachinesTest do
  @moduledoc """
  The machines of the coding agents (#71): a pairing code works once and for ten minutes, wrong ones
  end the open codes, unpairing ends the agent's own sign-in and Undo gives it back, a new key ends
  the old one, and nobody reaches another site's machines.
  """

  # The wrong codes are counted on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]

  import MishkaAutomation.Test.HubToolCase,
    only: [assert_allowed: 1, assert_denied: 1, call_tool: 3, people!: 1]

  import MishkaAutomation.Test.HubLua, only: [caller: 3]
  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]

  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]

  alias MishkaAutomation.{Coding, CodingMachine, HubCall, HubClient, Topics}
  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.Coding.Machines.{Code, Hello}
  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaAutomation.Settings.Installed

  @hello %{"version" => "0.0.1", "agents" => ["claude_code"], "boxes" => ["container"]}

  setup do
    people = people!(["admin:dashboard:automation:*"])
    project = create_project!([name: "Shop"], actor: people.admin, tenant: people.site.id)
    key = hub_key!(group: "dev", actor: people.admin, tenant: people.site.id)
    Map.merge(people, %{project: project, key: key})
  end

  defp machine!(ctx, opts \\ []) do
    [project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_machine()
    |> generate()
  end

  defp paired!(ctx, opts \\ []) do
    machine = machine!(ctx, opts)
    {:ok, machine} = Machines.pair_agent(sender(ctx), machine.__metadata__.code)
    machine
  end

  defp sender(ctx, user \\ nil),
    do: %{site_id: ctx.site.id, client_id: ctx.key.id, user_id: (user || ctx.admin).id}

  defp hello, do: @hello |> Hello.builder() |> elem(1)
  defp state(machine), do: read(machine).state

  defp read(%{id: id, site_id: site_id}),
    do: Ash.get!(CodingMachine, id, tenant: site_id, authorize?: false, load: [:state, :seen_at])

  defp client(ctx), do: Ash.get!(HubClient, ctx.key.id, tenant: ctx.site.id, authorize?: false)

  defp works?(client),
    do: is_nil(client.revoked_at) and DateTime.after?(client.ends_at, DateTime.utc_now())

  # The row's own times are its actions', so a test that needs a later hour writes them.
  defp aged!(machine, fields), do: Ash.Seed.update!(machine, fields)

  describe "the code" do
    test "pairs once: the machine waits, then is connected, and the code is nothing after", ctx do
      machine = machine!(ctx)
      code = machine.__metadata__.code
      assert code =~ ~r/^[2-9A-HJ-NP-Z]{3}-[2-9A-HJ-NP-Z]{3}$/
      assert state(machine) == :waiting

      ref = :telemetry_test.attach_event_handlers(self(), [Machines.paired_event()])
      assert {:ok, paired} = Machines.pair_agent(sender(ctx), String.downcase(code))
      assert paired.id == machine.id
      assert_receive {_event, ^ref, _count, %{machine_id: id, kind: :mcp}} when id == machine.id
      assert state(machine) == :connected

      other = %{
        sender(ctx)
        | client_id: hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id).id
      }

      assert {:error, sentence} = Machines.pair_agent(other, code)
      assert sentence =~ "does not work with this key"
    end

    test "ends after ten minutes, and a new one replaces it", ctx do
      machine = machine!(ctx)
      old = machine.__metadata__.code
      late = aged!(machine, %{code_ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})
      assert state(late) == :not_paired
      assert {:error, _not_valid} = Machines.pair_agent(sender(ctx), old)

      assert {:ok, renewed} = CodingMachine.change(late, :new_code, %{}, ctx.admin)
      assert renewed.__metadata__.code != old
      assert {:ok, _paired} = Machines.pair_agent(sender(ctx), renewed.__metadata__.code)
    end

    test "is kept only as a hash of its site, and is on no message", ctx do
      [topic] = Topics.coding(ctx.site.id)
      :ok = Application.fetch_env!(:mishka_cms_core, :endpoint).subscribe(topic)
      machine = machine!(ctx)
      code = machine.__metadata__.code

      assert machine.code_hash == Code.hash(code, ctx.site.id)
      assert machine.code_hash != Code.hash(code, ctx.other.id)
      assert_receive %Phoenix.Socket.Broadcast{event: "machine", payload: %{data: heard}}
      assert heard.id == machine.id
      refute inspect(heard, limit: :infinity, printable_limit: :infinity) =~ code
      assert {heard.code_hash, heard.key_hash} == {nil, nil}
    end

    test "five wrong ones end every open code of the site, and of no other", ctx do
      machine = machine!(ctx)
      project = create_project!([name: "Theirs"], actor: ctx.stranger, tenant: ctx.other.id)

      theirs =
        machine!(ctx, project_ids: [project.id], actor: ctx.stranger, tenant: ctx.other.id)

      ref = :telemetry_test.attach_event_handlers(self(), [Machines.wrong_event()])

      for n <- 1..5,
          do:
            assert(
              {:error, _} =
                Machines.pair_runner(ctx.site.id, "198.51.100.#{n}", "ZZZ-ZZZ", hello())
            )

      assert_receive {_event, ^ref, _count, %{burned: true}}
      assert {:error, _} = Machines.pair_agent(sender(ctx), machine.__metadata__.code)
      assert state(machine) == :not_paired
      assert state(theirs) == :waiting
    end

    test "whoever sent five wrong ones is not heard, not even with a right one", ctx do
      from = "203.0.113.9"
      for _ <- 1..5, do: Machines.pair_runner(ctx.site.id, from, "ZZZ-ZZZ", hello())
      code = machine!(ctx, kind: :runner).__metadata__.code
      assert {:error, _} = Machines.pair_runner(ctx.site.id, from, code, hello())
      assert {:ok, _paired} = Machines.pair_runner(ctx.site.id, "203.0.113.10", code, hello())
    end

    test "of a person's machine works only for that person's own agent", ctx do
      owner = create_user_with_permissions!([], site_id: ctx.site.id)
      code = machine!(ctx, owner_id: owner.id).__metadata__.code
      assert {:error, foreign} = Machines.pair_agent(sender(ctx), code)
      assert foreign =~ "must act as the person the machine belongs to"
      # Nobody learns from the words whether the code exists.
      assert {:error, ^foreign} = Machines.pair_agent(sender(ctx), "ZZZ-ZZZ")
      assert {:ok, _paired} = Machines.pair_agent(sender(ctx, owner), code)
    end

    test "pairs one machine with one agent, a runner's code no agent, and nothing while off",
         ctx do
      paired!(ctx)

      assert {:error, sentence} =
               Machines.pair_agent(sender(ctx), machine!(ctx).__metadata__.code)

      assert sentence =~ "already"

      other = %{
        sender(ctx)
        | client_id: hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id).id
      }

      runner = machine!(ctx, kind: :runner).__metadata__.code
      assert {:error, _} = Machines.pair_agent(other, runner)

      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false)
      assert {:error, _} = Machines.pair_runner(ctx.site.id, "203.0.113.20", runner, hello())
    end
  end

  describe "an agent on the hub" do
    setup ctx do
      caller = &caller(ctx.admin, ctx.site.id, client_id: &1, group: "dev", read_only: false)
      %{agent: caller.(ctx.key.id), as: caller}
    end

    test "has no tool that makes a code: only a person does, on the page" do
      reach =
        for tool <- Catalog.tools(), tool.resource == CodingMachine, do: {tool.name, tool.action}

      assert {"machines.pair", :pair_agent} in reach
      making = [:pair, :master_pair, :new_code, :new_key]
      assert Enum.filter(reach, fn {_name, action} -> action in making end) == []
    end

    test "reads what the tool takes, and the log keeps no code", ctx do
      tool = Enum.find(Catalog.tools(), &(&1.name == "machines.pair"))

      assert %{"pairing_token" => %{"description" => _such_as}} =
               Tool.schema(tool)["properties"]["input"]["properties"]

      code = machine!(ctx).__metadata__.code
      ctx.agent |> call_tool("machines.pair", %{"pairing_token" => code}) |> assert_allowed()
      calls = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)
      assert calls != []
      refute inspect(calls, limit: :infinity, printable_limit: :infinity) =~ code
    end

    test "hears the same words for a used, an ended, another site's and a wrong code, five times",
         ctx do
      used = machine!(ctx).__metadata__.code
      other = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)
      tried = &call_tool(&1, "machines.pair", %{"pairing_token" => &2})
      assert_allowed(tried.(ctx.as.(other.id), used))

      ended = machine!(ctx)
      aged!(ended, %{code_ends_at: DateTime.add(DateTime.utc_now(), -1, :second)})
      project = create_project!([name: "Theirs"], actor: ctx.stranger, tenant: ctx.other.id)

      theirs =
        machine!(ctx, project_ids: [project.id], actor: ctx.stranger, tenant: ctx.other.id)

      codes = [used, ended.__metadata__.code, theirs.__metadata__.code, "ZZZ-ZZZ", "ZZZ-ZZ2"]
      refused = for code <- codes, do: ctx.agent |> tried.(code) |> assert_denied() |> inspect()
      assert [words] = Enum.uniq(refused)
      assert words =~ "does not work with this key"
      assert words =~ "must act as the person the machine belongs to"

      right = machine!(ctx).__metadata__.code
      assert ctx.agent |> tried.(right) |> assert_denied() |> inspect() == words
      assert state(theirs) == :waiting
    end
  end

  describe "a paired machine" do
    test "reads as idle once it has not called for five minutes", ctx do
      quiet = DateTime.add(DateTime.utc_now(), -6, :minute)
      runner = machine!(ctx, kind: :runner)

      {:ok, runner} =
        Machines.pair_runner(ctx.site.id, "203.0.113.30", runner.__metadata__.code, hello())

      assert state(runner) == :connected
      idle = aged!(runner, %{last_seen_at: quiet})
      assert state(idle) == :idle
      assert {:ok, _heard} = Machines.heard(idle, hello())
      assert state(runner) == :connected
    end

    test "is counted with its site's connected and idle ones", ctx do
      paired!(ctx)
      machine!(ctx)

      idle = machine!(ctx, kind: :runner).__metadata__.code
      {:ok, idle} = Machines.pair_runner(ctx.site.id, "203.0.113.50", idle, hello())
      aged!(idle, %{last_seen_at: DateTime.add(DateTime.utc_now(), -1, :hour)})

      assert Machines.counts(ctx.site.id) == %{connected: 1, idle: 1}
      assert Machines.counts(ctx.other.id) == Machines.counts(nil)
    end

    test "paused says so, and works again", ctx do
      machine = paired!(ctx)
      {:ok, machine} = CodingMachine.change(machine, :pause, %{}, ctx.admin)
      assert state(machine) == :paused
      {:ok, machine} = CodingMachine.change(machine, :resume, %{}, ctx.admin)
      assert state(machine) == :connected
    end

    test "whose key was revoked on the hub, or ended, is connected no more", ctx do
      machine = paired!(ctx)
      ends_at = client(ctx).ends_at
      past = DateTime.add(DateTime.utc_now(), -1, :minute)
      Ash.Seed.update!(client(ctx), %{ends_at: past})
      assert state(machine) == :key_ended

      Ash.Seed.update!(client(ctx), %{ends_at: ends_at})
      assert state(machine) == :connected

      ctx
      |> client()
      |> Ash.Changeset.for_update(:revoke, %{why: "Lost"}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert state(machine) == :key_ended
      assert %{connected: 0} = Machines.counts(ctx.site.id)
    end

    test "unpaired ends the agent's sign-in at once, and Undo gives it its time back", ctx do
      ends_at = client(ctx).ends_at
      machine = paired!(ctx)
      assert {:error, _no_why} = CodingMachine.change(machine, :unpair, %{}, ctx.admin)

      {:ok, gone} =
        CodingMachine.change(machine, :unpair, %{why: "The laptop was replaced"}, ctx.admin)

      assert state(gone) == :unpaired
      refute works?(client(ctx))

      {:ok, back} = CodingMachine.change(gone, :undo_unpair, %{}, ctx.admin)
      assert state(back) == :connected
      assert client(ctx).ends_at == ends_at
    end

    test "unpaired with its key kept takes only the machine off, for good too", ctx do
      ends_at = client(ctx).ends_at
      why = %{why: "The key is for more", keep_key: true}
      {:ok, gone} = CodingMachine.change(paired!(ctx), :unpair, why, ctx.admin)
      assert {state(gone), gone.key_kept} == {:unpaired, true}
      assert works?(client(ctx))

      {:ok, back} = CodingMachine.change(gone, :undo_unpair, %{}, ctx.admin)
      assert {state(back), back.key_kept} == {:connected, false}
      assert client(ctx).ends_at == ends_at

      {:ok, gone} = CodingMachine.change(back, :unpair, why, ctx.admin)
      gone |> aged_unpaired!() |> AshOban.run_trigger(:close)
      assert %{success: 1} = Oban.drain_queue(queue: :automation)
      assert %{closed_at: %DateTime{}} = read(gone)
      assert {client(ctx).revoked_at, client(ctx).ends_at} == {nil, ends_at}
    end

    test "unpaired for ten minutes is over: its sign-in is revoked and Undo is refused", ctx do
      {:ok, gone} = CodingMachine.change(paired!(ctx), :unpair, %{why: "Sold"}, ctx.admin)
      gone = aged_unpaired!(gone)
      AshOban.run_trigger(gone, :close)
      assert %{success: 1} = Oban.drain_queue(queue: :automation)

      assert client(ctx).revoked_at
      assert %{closed_at: %DateTime{}} = closed = read(gone)
      assert {:error, _over} = CodingMachine.change(closed, :undo_unpair, %{}, ctx.admin)
      assert {:ok, again} = CodingMachine.change(closed, :new_code, %{}, ctx.admin)
      assert state(again) == :waiting
    end

    test "with a new key loses the old one for good and waits for a new pairing", ctx do
      runner = machine!(ctx, kind: :runner)

      {:ok, runner} =
        Machines.pair_runner(ctx.site.id, "203.0.113.40", runner.__metadata__.code, hello())

      key = runner.__metadata__.key
      assert %{id: id} = Machines.of_key(ctx.site.id, key)
      assert id == runner.id
      assert Machines.of_key(ctx.other.id, key) == nil

      {:ok, renewed} =
        CodingMachine.change(runner, :new_key, %{why: "Left on a train"}, ctx.admin)

      assert Machines.of_key(ctx.site.id, key) == nil
      assert state(renewed) == :waiting

      mcp = paired!(ctx)
      {:ok, _renewed} = CodingMachine.change(mcp, :new_key, %{why: "Leaked"}, ctx.admin)
      assert client(ctx).revoked_at
    end
  end

  describe "who" do
    test "a reader changes nothing, an owner unpairs their own, and a stranger finds nothing",
         ctx do
      reader =
        create_user_with_permissions!(["admin:dashboard:automation:agents"],
          site_id: ctx.site.id
        )

      machine = machine!(ctx, owner_id: reader.id)

      assert {:ok, _seen} = CodingMachine.of(machine.id, reader)
      assert {:error, %Ash.Error.Forbidden{}} = CodingMachine.change(machine, :pause, %{}, reader)
      assert {:error, _gone} = CodingMachine.of(machine.id, ctx.stranger)
      assert {:error, _refused} = CodingMachine.change(machine, :pause, %{}, ctx.stranger)
      assert {:ok, _gone} = CodingMachine.change(machine, :unpair, %{why: "Mine"}, reader)
    end

    test "a master makes one on the site they pick, and changes any", ctx do
      machine =
        [project_ids: [ctx.project.id], site_id: ctx.site.id, actor: ctx.master]
        |> coding_machine()
        |> generate()

      assert machine.site_id == ctx.site.id
      assert {:ok, read} = CodingMachine.of(machine.id, ctx.master)
      assert {:ok, %{at_once: 3}} = CodingMachine.change(read, :edit, %{at_once: 3}, ctx.master)
    end

    test "what does not fit is refused with a sentence of its field", ctx do
      for {opts, field, words} <- [
            {[project_ids: []], :project_ids, "at least one"},
            {[project_ids: [Ash.UUID.generate()]], :project_ids, "of this site"},
            {[at_once: 9], :at_once, "whole number between"},
            {[agent: "somebody"], :agent, "the list"}
          ] do
        params =
          %{name: "One", project_ids: [ctx.project.id]} |> Map.merge(Map.new(opts))

        assert {:error, %{errors: errors}} =
                 CodingMachine
                 |> Ash.Changeset.for_create(:pair, params, actor: ctx.admin, tenant: ctx.site.id)
                 |> Ash.create()

        assert Enum.any?(errors, &(&1.field == field and &1.message =~ words)), inspect(errors)
      end
    end

    test "two machines of a site share no name until one is unpaired, and a server runner is one",
         ctx do
      first = paired!(ctx, name: "Desk")

      assert_raise Ash.Error.Invalid, ~r/Another machine has this name/, fn ->
        machine!(ctx, name: "desk")
      end

      {:ok, _gone} = CodingMachine.change(first, :unpair, %{why: "Sold"}, ctx.admin)
      assert machine!(ctx, name: "desk")

      machine!(ctx, kind: :server, at_once: 20)

      assert_raise Ash.Error.Invalid, ~r/has its server runner/, fn ->
        machine!(ctx, kind: :server)
      end
    end

    test "the place of the server runner is free at once when it is unpaired, for good", ctx do
      never_paired = %{}
      paired = %{paired_at: DateTime.utc_now(), key_hash: "a hash"}

      for fields <- [never_paired, paired] do
        server = ctx |> machine!(kind: :server) |> aged!(fields)
        {:ok, gone} = CodingMachine.change(server, :unpair, %{why: "Moved"}, ctx.admin)
        assert %{closed_at: %DateTime{}, key_hash: nil, unpaired_why: "Moved"} = gone
        assert {:error, _over} = CodingMachine.change(gone, :undo_unpair, %{}, ctx.admin)
      end

      assert machine!(ctx, kind: :server)
    end
  end

  test "a machine whose code was never used goes a day after it ended", ctx do
    stale = aged!(machine!(ctx), %{code_ends_at: DateTime.add(DateTime.utc_now(), -2, :day)})
    AshOban.run_trigger(stale, :forget)
    assert %{success: 1} = Oban.drain_queue(queue: :automation)

    assert Ash.get!(CodingMachine, stale.id,
             tenant: ctx.site.id,
             authorize?: false,
             not_found_error?: false
           ) == nil
  end

  defp aged_unpaired!(machine),
    do: aged!(machine, %{unpaired_at: DateTime.add(DateTime.utc_now(), -11, :minute)})
end
