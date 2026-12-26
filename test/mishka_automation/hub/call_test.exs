# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CallTest do
  @moduledoc """
  The hub's door (#173): a tool the caller may use runs as its person on its site; anything else
  is refused with one log row and the action never runs; a tool that asks first opens a card and
  runs once when it is approved; a loop waits; every call is one telemetry span.
  """
  # The test's tools and checks are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Hub.{Auth, Call, Caller, Catalog, Numbers}
  alias MishkaAutomation.{HubCall, HubClient, Project, Scope}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubRefusingCheck, HubSink, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Run
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"

  defmodule RaisingCheck do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 10}

    @impl true
    def call(_data), do: raise(ArgumentError, "a check's own bug")
  end

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!(
        [@area, "admin:dashboard:automation:hub:keys", "admin:dashboard:automation:decision"],
        site_id: site.id
      )

    client =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "agent", group: "dev"},
        actor: staff,
        tenant: site.id
      )
      |> Ash.create!()

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, staff: staff, client: client, admin: admin}
  end

  defp caller(ctx, opts \\ []) do
    {:ok, caller} =
      Caller.builder(%{
        user: Keyword.get(opts, :user, ctx.staff),
        site_id: ctx.site.id,
        client_id: ctx.client.id,
        group: Keyword.get(opts, :group, "dev"),
        read_only: Keyword.get(opts, :read_only, false),
        calls_a_minute: Keyword.get(opts, :calls_a_minute, 60)
      })

    caller
  end

  defp calls(ctx),
    do:
      HubCall
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

  defp projects(ctx), do: Ash.read!(Project, authorize?: false, tenant: ctx.site.id)

  defp policy(ctx, name, policy),
    do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), policy)

  test "a tool the caller may use runs as its person, with one log row and one span", ctx do
    ref = watch_telemetry([Call.event() ++ [:stop]])

    assert {:ok, %{"name" => "Made by an agent", "made" => [_line]}} =
             Call.run(caller(ctx), "hub_test:project:create", %{
               "input" => %{"name" => "Made by an agent"}
             })

    assert [%{name: "Made by an agent"}] = projects(ctx)

    assert [%HubCall{outcome: :ok, tool: "hub_test:project:create", group: "dev"} = row] =
             calls(ctx)

    assert row.user_id == ctx.staff.id and row.client_id == ctx.client.id
    assert is_integer(row.ms) and is_binary(row.answer["id"])

    assert_receive {[:mishka_cms, :automation_hub, :call, :stop], ^ref, %{duration: _},
                    %{outcome: :ok, tool: "hub_test:project:create"}}
  end

  test "a call a workflow's step makes keeps its run, so the tool's numbers count it once", ctx do
    run_id = Ash.UUID.generate()

    {:ok, step} =
      Caller.builder(%{
        user: ctx.staff,
        site_id: ctx.site.id,
        group: "dev",
        read_only: false,
        origin: %{workflow_id: Ash.UUID.generate(), run_id: run_id, depth: 0}
      })

    assert {:ok, _made} =
             Call.run(step, "hub_test:project:create", %{"input" => %{"name" => "From a step"}})

    assert {:ok, _made} =
             Call.run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => "Agent"}})

    assert ctx |> calls() |> Enum.map(& &1.run_id) == [run_id, nil]
  end

  test "a read hands on the records with how many there are", ctx do
    MishkaAutomation.Test.Factory.create_project!([name: "One"],
      actor: ctx.staff,
      tenant: ctx.site.id
    )

    assert {:ok, %{"records" => [%{"name" => "One"}], "more" => false}} =
             Call.run(caller(ctx, group: "content"), "hub_test:project:read", %{})
  end

  test "a forged name, another group's tool, a read-only change and a Never tool are refused, each logged, nothing runs",
       ctx do
    policy(ctx, "hub_test:project:update", :never)

    refusals = [
      {caller(ctx), "hub_test:project:forged"},
      {caller(ctx, group: "content"), "hub_test:project:create"},
      {caller(ctx, read_only: true), "hub_test:project:create"}
    ]

    for {caller, name} <- refusals do
      assert {:refused, :not_found} =
               Call.run(caller, name, %{"input" => %{"name" => "Should not exist"}})
    end

    assert {:refused, {:never, never}} =
             Call.run(caller(ctx), "hub_test:project:update", %{"input" => %{"name" => "x"}})

    assert never =~ "The Library choice says Never for hub_test:project:update"
    assert projects(ctx) == []

    assert ctx |> calls() |> Enum.map(&{&1.outcome, &1.reason}) ==
             List.duplicate({:refused, "not_found"}, 3) ++ [{:refused, "never"}]
  end

  test "a rule of the site that says Never names itself and its reason, and nothing runs", ctx do
    {:ok, _rule} =
      MishkaAutomation.Hub.Rules.add(ctx.admin, ctx.site.id, %{
        tool: "hub_test:project:create",
        cap: :never,
        line: "Projects are made by people"
      })

    for user <- [ctx.staff, create_user_with_permissions!(["*"])] do
      assert {:refused, {:never, never}} =
               Call.run(caller(ctx, user: user), "hub_test:project:create", %{
                 "input" => %{"name" => "x"}
               })

      assert never =~ "A rule of this site says Never for hub_test:project:create"
      assert never =~ "Projects are made by people"
    end

    assert projects(ctx) == []
    assert ctx |> calls() |> Enum.map(& &1.reason) == ["rule:site", "rule:site"]
  end

  test "the action's own policy forbids a person without the permission, catalogue or not", ctx do
    stranger = create_user_with_permissions!(["admin:dashboard:blog"], site_id: ctx.site.id)
    tool = Enum.find(Catalog.tools(), &(&1.name == "hub_test:project:create"))

    assert {:refused, :not_found} =
             Call.run(caller(ctx, user: stranger), "hub_test:project:create", %{
               "input" => %{"name" => "x"}
             })

    assert {:error, %Ash.Error.Forbidden{}} =
             Run.call(tool, %{"name" => "x"},
               actor: stranger,
               tenant: ctx.site.id,
               authorize?: true
             )

    assert projects(ctx) == []
  end

  test "a check plugin refuses with its sentence, and a sink hears every written call", ctx do
    :ok = plug_in("hub:checks", HubRefusingCheck)
    :ok = plug_in("hub:call_sinks", HubSink)
    Process.register(self(), :hub_sink_test)

    assert {:refused, {:check, "This name is blocked on this site."}} =
             Call.run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => "blocked"}})

    assert_receive {:hub_sink, %HubCall{outcome: :refused, reason: "check", pending: nil}}

    assert {:refused, {:check, "This name is blocked on this site."}} =
             Call.run(caller(ctx), "hub_test:project:create", %{"name" => "blocked"})

    assert projects(ctx) == []
  end

  test "a check that raises before a refusing one refuses the call, naming it, and runs nothing",
       ctx do
    :ok = plug_in("hub:checks", RaisingCheck, %{priority: 10})
    :ok = plug_in("hub:checks", HubRefusingCheck, %{priority: 50})

    {result, log} =
      with_log(fn ->
        Call.run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => "blocked"}})
      end)

    assert {:refused, {:check, sentence}} = result
    assert sentence =~ inspect(RaisingCheck)
    refute sentence =~ "blocked on this site"
    assert log =~ inspect(RaisingCheck)
    refute log =~ "a check's own bug"
    assert projects(ctx) == []
  end

  test "a call its action refuses is told so and asks nobody; one it takes asks", ctx do
    policy(ctx, "hub_test:project:create", :ask)
    long = %{"input" => %{"name" => String.duplicate("x", 61)}}

    assert {:refused, {:invalid, sentence, %{"class" => "invalid"}}} =
             Call.run(caller(ctx), "hub_test:project:create", long)

    assert sentence =~ "60"
    assert MishkaAutomation.list_waits!(actor: ctx.admin, tenant: ctx.site.id) == []
    assert projects(ctx) == []

    # Nothing is written by the check itself.
    assert {:asked, _card} =
             Call.run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => "Fine"}})

    assert projects(ctx) == []
  end

  describe "a dry run" do
    test "a create is checked and shows what it would make, and nothing is written or logged",
         ctx do
      ref = watch_telemetry([Call.dry_run_event() ++ [:stop]])

      assert {:ok, %{"would" => "create", "changes" => %{"name" => "Dry"}} = preview} =
               Call.dry_run(caller(ctx), "hub_test:project:create", %{
                 "input" => %{"name" => "Dry"}
               })

      refute Map.has_key?(preview["changes"], "site_id")
      assert projects(ctx) == []
      assert calls(ctx) == []

      assert_receive {[:mishka_cms, :automation_hub, :dry_run, :stop], ^ref, _measurements,
                      %{outcome: :ok, tool: "hub_test:project:create"}}
    end

    test "arguments the action refuses answer its sentence, and an unknown one is named", ctx do
      assert {:invalid, sentence} =
               Call.dry_run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => ""}})

      assert sentence =~ "Name is required"

      assert {:invalid, unknown} =
               Call.dry_run(caller(ctx), "hub_test:project:create", %{
                 "input" => %{"name" => "Fine", "colour" => "red"}
               })

      assert unknown =~ "colour"
      assert projects(ctx) == []
    end

    test "an update shows each field from and to, and the record stays as it was", ctx do
      project =
        MishkaAutomation.Test.Factory.create_project!([name: "One"],
          actor: ctx.staff,
          tenant: ctx.site.id
        )

      assert {:ok, %{"would" => "update", "record" => id, "changes" => changes}} =
               Call.dry_run(caller(ctx), "hub_test:project:update", %{
                 "id" => project.id,
                 "input" => %{"name" => "Two"}
               })

      assert id == project.id
      assert changes == %{"name" => %{"from" => "One", "to" => "Two"}}
      assert [%{name: "One"}] = projects(ctx)

      assert {:invalid, _no_id} =
               Call.dry_run(caller(ctx), "hub_test:project:update", %{"input" => %{"name" => "x"}})

      # It asks first, so a record that is not on the caller's site is refused before anything.
      assert {:refused, {:check, _not_there}} =
               Call.dry_run(caller(ctx), "hub_test:project:update", %{
                 "id" => Ash.UUID.generate(),
                 "input" => %{"name" => "x"}
               })
    end

    test "the action's policy decides: a member who may not change it is refused", ctx do
      project =
        MishkaAutomation.Test.Factory.create_project!([name: "Theirs"],
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: project.id,
        user_id: ctx.staff.id,
        role: :viewer
      })

      # Refused by name of what it wants, before anybody is asked.
      assert {:refused, {:check, _why}} =
               Call.dry_run(caller(ctx), "hub_test:project:update", %{
                 "id" => project.id,
                 "input" => %{"name" => "Mine now"}
               })

      assert [%{name: "Theirs"}] = projects(ctx)
    end

    test "the door's checks hold, and Ask first does not ask since nothing runs", ctx do
      policy(ctx, "hub_test:project:create", :ask)

      assert {:ok, %{"would" => "create"}} =
               Call.dry_run(caller(ctx), "hub_test:project:create", %{
                 "input" => %{"name" => "Asked?"}
               })

      assert Ash.read!(MishkaAutomation.Wait, authorize?: false, tenant: ctx.site.id) == []

      assert {:refused, :not_found} =
               Call.dry_run(caller(ctx, read_only: true), "hub_test:project:create", %{
                 "input" => %{"name" => "x"}
               })

      policy(ctx, "hub_test:project:create", :never)

      assert {:refused, {:never, _never}} =
               Call.dry_run(caller(ctx), "hub_test:project:create", %{
                 "input" => %{"name" => "x"}
               })

      assert calls(ctx) == []
    end
  end

  describe "ask first" do
    setup ctx do
      policy(ctx, "hub_test:project:create", :ask)
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:wait:#{ctx.site.id}:changed")
      :ok
    end

    defp asked!(ctx, name) do
      assert {:asked, %{call: call_id, card: card_id, status: "waiting"}} =
               Call.run(caller(ctx), "hub_test:project:create", %{"input" => %{"name" => name}})

      assert_receive %Phoenix.Socket.Broadcast{
        event: "open_hub",
        payload: %{data: %{id: ^card_id, purpose: :hub}}
      }

      {call_id, Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)}
    end

    test "a yes runs the call once, on the caller's next look", ctx do
      {call_id, card} = asked!(ctx, "Approved one")

      assert card.state == :open and card.decision["answered_by"] == ["user:" <> ctx.staff.id]
      assert projects(ctx) == []
      assert {:asked, %{status: "waiting"}} = Call.status(caller(ctx), call_id)

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert {:ok, %{"name" => "Approved one"}} = Call.status(caller(ctx), call_id)
      assert {:done, :ok} = Call.status(caller(ctx), call_id)
      assert [%{name: "Approved one"}] = projects(ctx)

      assert %HubCall{outcome: :ok, pending: nil, ran_at: %DateTime{}} =
               Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.site.id)
    end

    test "the row and the card name what made the call ask first", ctx do
      {call_id, card} = asked!(ctx, "Named why")

      assert %HubCall{reason: "policy:site"} =
               Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.site.id)

      assert card.decision["why"] =~ "This site sets this tool to Ask first."

      project =
        MishkaAutomation.Test.Factory.create_project!([name: "Kept"],
          actor: ctx.staff,
          tenant: ctx.site.id
        )

      assert Tools.of("hub_test:project:destroy").default == :ask

      assert {:asked, %{call: removal, card: removal_card}} =
               Call.run(caller(ctx), "hub_test:project:destroy", %{"id" => project.id})

      assert %HubCall{reason: "library"} =
               Ash.get!(HubCall, removal, authorize?: false, tenant: ctx.site.id)

      assert Ash.get!(MishkaAutomation.Wait, removal_card, authorize?: false, tenant: ctx.site.id).decision[
               "why"
             ] =~ "by its default in the Library"
    end

    test "a master's card names the master it acts as, and only a master releases it", ctx do
      master = create_user_with_permissions!(["*"])
      as_master = caller(ctx, user: master)

      assert {:asked, %{call: call_id, card: card_id}} =
               Call.run(as_master, "hub_test:project:create", %{
                 "input" => %{"name" => "Master's"}
               })

      card = Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)
      assert card.decision["acts_as"] == master.id

      assert {:error, error} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert Exception.message(error) =~
               "Only a master can answer this one: the agent asks as somebody who is not of this site."

      assert {:asked, %{status: "waiting"}} = Call.status(as_master, call_id)

      {:ok, _answered} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, master)
      assert {:ok, %{"name" => "Master's"}} = Call.status(as_master, call_id)
    end

    test "a secret sent beside input is refused by its name, and its value is never logged or broadcast",
         ctx do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:#{ctx.site.id}:hub")

      args = %{
        "input" => %{"name" => "Kept_one"},
        "password" => "hunter2-redact-me",
        "secret_token" => "SHOULD-BE-REDACTED-xyz123",
        "apiKey" => "abc123"
      }

      assert {:refused, {:invalid, sentence, _table}} =
               Call.run(caller(ctx), "hub_test:project:create", args)

      assert sentence =~ "apiKey, password, secret_token was sent beside input"
      refute sentence =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/

      assert [%HubCall{outcome: :refused, reason: "invalid"} = row] =
               Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

      assert HubCall.refusal(row) == sentence
      refute inspect(row, limit: :infinity) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/
      assert_receive %Phoenix.Socket.Broadcast{event: "log", payload: payload}
      refute inspect(payload) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/
      refute Ash.exists?(Project, tenant: ctx.site.id, authorize?: false)
    end

    test "a call's arguments are never logged, shown on the card or broadcast in clear, and the call still runs with them",
         ctx do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:#{ctx.site.id}:hub")

      args = %{"input" => %{"name" => "Kept_one"}}

      assert {:asked, %{call: call_id, card: card_id}} =
               Call.run(caller(ctx), "hub_test:project:create", args)

      row = Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.site.id)
      card = Ash.get!(MishkaAutomation.Wait, card_id, authorize?: false, tenant: ctx.site.id)

      for shown <- [row.args, card.decision, card.title] do
        refute inspect(shown) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/
      end

      assert row.args["name"] == "Kept_one"
      assert %{"sealed" => sealed} = row.pending

      assert MishkaCmsCore.Settings.open(sealed, "mishka_automation hub pending call") =~
               "Kept_one"

      refute inspect(row.pending, limit: :infinity) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/

      stored =
        MishkaAutomation.Repo.query!(
          "SELECT pending::text FROM mishka_automation_hub_calls WHERE id = $1",
          [Ecto.UUID.dump!(call_id)]
        )

      refute inspect(stored.rows) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123|Kept_one/

      assert_receive %Phoenix.Socket.Broadcast{event: "log", payload: payload}
      refute inspect(payload) =~ ~r/hunter2|SHOULD-BE-REDACTED|abc123/

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert {:ok, %{"name" => "Kept_one"}} = Call.status(caller(ctx), call_id)
    end

    test "an approved call passes the checks again, as they stand when it runs", ctx do
      {call_id, card} = asked!(ctx, "blocked")
      :ok = plug_in("hub:checks", HubRefusingCheck)

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert {:refused, {:check, "This name is blocked on this site."}} =
               Call.status(caller(ctx), call_id)

      assert projects(ctx) == []
      assert {:done, :refused} = Call.status(caller(ctx), call_id)
    end

    test "an approved call whose kept arguments open no more runs nothing", ctx do
      policy(ctx, "hub_test:project:read", :ask)

      for name <- ["Shown", "Not shown"],
          do:
            MishkaAutomation.Test.Factory.create_project!([name: name],
              actor: ctx.staff,
              tenant: ctx.site.id
            )

      caller = caller(ctx, group: "content")
      args = %{"filter" => %{"name" => %{"eq" => "Shown"}}}

      assert {:asked, %{call: call_id, card: card_id}} =
               Call.run(caller, "hub_test:project:read", args)

      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_hub_calls SET pending = jsonb_set(pending, '{sealed}', '\"other\"') WHERE id = $1",
        [Ecto.UUID.dump!(call_id)]
      )

      {:ok, _answered} =
        MishkaAutomation.Wait
        |> Ash.get!(card_id, authorize?: false, tenant: ctx.site.id)
        |> Scope.update(:answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      assert {:refused, {:changed, said}} = Call.status(caller, call_id)
      assert said =~ "nothing ran"
      assert {:done, :refused} = Call.status(caller, call_id)
    end

    test "a no ends the call refused and nothing runs", ctx do
      {call_id, card} = asked!(ctx, "Refused one")

      {:ok, _answered} =
        Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "rejected", "note" => "Not this one"}},
          ctx.staff
        )

      assert {:refused, {:rejected, _why}} = Call.status(caller(ctx), call_id)
      assert projects(ctx) == []

      assert {:refused, {:rejected, "A person said no" <> _why}} =
               Call.status(caller(ctx), call_id)
    end

    test "the same call while its card waits answers that card's call and opens no other; another input, another key or an answered card opens its own",
         ctx do
      cards = fn ->
        MishkaAutomation.Wait |> Ash.read!(authorize?: false, tenant: ctx.site.id) |> length()
      end

      {call_id, card} = asked!(ctx, "Once")
      args = %{"input" => %{"name" => "Once"}}

      for _again <- 1..3 do
        assert {:asked, %{call: ^call_id, card: card_id, status: "waiting"}} =
                 Call.run(caller(ctx), "hub_test:project:create", args)

        assert card_id == card.id
      end

      assert cards.() == 1
      assert Enum.count(calls(ctx), &(&1.outcome == :asked)) == 4

      {other_input, _card} = asked!(ctx, "Twice")

      another =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "another", group: "dev"},
          actor: ctx.staff,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      assert {:asked, %{call: theirs}} =
               Call.run(%{caller(ctx) | client_id: another.id}, "hub_test:project:create", args)

      assert cards.() == 3 and call_id not in [other_input, theirs]

      {:ok, _answered} =
        Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "rejected", "note" => "Not now"}},
          ctx.staff
        )

      assert {:asked, %{call: anew}} = Call.run(caller(ctx), "hub_test:project:create", args)
      assert anew != call_id and cards.() == 4
      assert {:refused, {:rejected, _why}} = Call.status(caller(ctx), call_id)
      assert projects(ctx) == []
    end

    test "another client cannot look at or run the call", ctx do
      {call_id, card} = asked!(ctx, "Theirs")

      {:ok, _answered} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.staff)

      other = %{caller(ctx) | client_id: Ecto.UUID.generate()}
      assert {:refused, :call_not_found} = Call.status(other, call_id)
      assert {:refused, :call_not_found} = Call.status(caller(ctx), Ecto.UUID.generate())
      assert projects(ctx) == []
    end
  end

  describe "a site admin's own key that may change things" do
    setup ctx do
      writer =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "editor", group: "all", read_only: false},
          actor: ctx.staff,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      %{writer: writer, token: writer.__metadata__.token}
    end

    defp signed_in(ctx) do
      Plug.Test.conn(:post, "/mcp/all")
      |> Plug.Conn.assign(:current_site, ctx.site)
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> ctx.token)
      |> Auth.caller("all")
    end

    defp holds!(user, names) do
      user
      |> Ash.Changeset.for_update(
        :assign_permissions,
        %{permission_ids: Enum.map(names, &named_permission!(&1).id)},
        authorize?: false,
        tenant: user.site_id
      )
      |> Ash.update!()
    end

    test "runs a change it holds, and refuses and logs one it does not hold", ctx do
      {:ok, caller} = signed_in(ctx)
      refute caller.read_only

      assert {:ok, %{"name" => "By the editor"}} =
               Call.run(caller, "hub_test:project:create", %{
                 "input" => %{"name" => "By the editor"}
               })

      assert {:refused, :not_found} =
               Call.run(caller, "runtime:layout:create", %{
                 "input" => %{"name" => "x", "path" => "/x", "template" => "<div></div>"}
               })

      assert [%{name: "By the editor"}] = projects(ctx)

      assert ctx |> calls() |> Enum.map(&{&1.tool, &1.outcome}) == [
               {"hub_test:project:create", :ok},
               {"runtime:layout:create", :refused}
             ]
    end

    test "finds no record of another site", ctx do
      other = create_site!()
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
      theirs_admin = create_user_with_permissions!([@area], site_id: other.id)

      theirs =
        MishkaAutomation.Test.Factory.create_project!([name: "Theirs"],
          actor: theirs_admin,
          tenant: other.id
        )

      policy(ctx, "hub_test:project:update", :alone)
      {:ok, caller} = signed_in(ctx)

      assert {:failed, _sentence} =
               Call.run(caller, "hub_test:project:update", %{
                 "id" => theirs.id,
                 "input" => %{"name" => "Taken"}
               })

      assert Ash.get!(Project, theirs.id, authorize?: false, tenant: other.id).name == "Theirs"
    end

    test "is refused the very next call once its person loses the permission, and signs in no more without staff",
         ctx do
      {:ok, caller} = signed_in(ctx)

      assert {:ok, _made} =
               Call.run(caller, "hub_test:project:create", %{"input" => %{"name" => "First"}})

      holds!(ctx.staff, ["admin:dashboard:automation:hub:keys"])
      {:ok, caller} = signed_in(ctx)

      assert {:refused, :not_found} =
               Call.run(caller, "hub_test:project:create", %{"input" => %{"name" => "Second"}})

      holds!(ctx.staff, [])
      assert {:error, :unauthorized} = signed_in(ctx)
      assert [%{name: "First"}] = projects(ctx)
    end
  end

  test "a loop is refused after the limit with the time to wait, logged once", ctx do
    looping = caller(ctx, group: "content", calls_a_minute: 3)

    for _call <- 1..3,
        do: assert({:ok, _answer} = Call.run(looping, "hub_test:project:read", %{}))

    for _call <- 1..4 do
      assert {:refused, {:slow_down, ms}} = Call.run(looping, "hub_test:project:read", %{})
      assert ms in 1..60_000
    end

    assert ctx |> calls() |> Enum.count(&(&1.reason == "slow_down")) == 1
  end

  test "one read call costs its own queries and the log row", ctx do
    {answer, queries} =
      queries(fn -> Call.run(caller(ctx, group: "content"), "hub_test:project:read", %{}) end)

    assert {:ok, _read} = answer
    assert Enum.count(queries, &(&1 == "mishka_automation_hub_calls")) == 1
    assert Enum.drop(queries, 4) == [], "more than 4 queries: #{inspect(queries)}"
  end

  test "the numbers count today's calls, answered, asked and refused, in 24 bars", ctx do
    policy(ctx, "hub_test:project:update", :never)
    {:ok, _answer} = Call.run(caller(ctx, group: "content"), "hub_test:project:read", %{})
    {:refused, _reason} = Call.run(caller(ctx), "hub_test:project:update", %{})

    assert {:ok, %{calls: 2, answered: 1, asked: 0, refused: 1, bars: bars}} =
             Numbers.of(ctx.site.id)

    assert length(bars) == 24 and Enum.sum(bars) == 2

    assert {:ok, %{calls: 1}} = Numbers.of(ctx.site.id, tool: "hub_test:project:read")
  end
end
