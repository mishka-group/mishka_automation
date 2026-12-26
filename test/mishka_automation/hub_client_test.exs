# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubClientTest do
  @moduledoc """
  The MCP hub's access keys (#172, ADR 0034): a key is shown once and kept only as a hash in its
  own row, rotates at once or after a window, ends within six months, is one user on one site, and only a master or staff of its site lets one change things.
  Who may make, read, rotate, revoke and rescope a key, and as whom it may act.
  """
  # The remind trigger drains the shared automation queue.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Hub, only: [hub_key_client: 1, open_to_site_users!: 1]

  require Ash.Query

  alias MishkaAutomation.Hub.Key
  alias MishkaAutomation.{HubClient, HubKey}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    other = create_site!()
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")

    %{
      site: site,
      other: other,
      maker:
        create_user_with_permissions!([@keys, "admin:dashboard:automation:run"], site_id: site.id),
      manager:
        create_user_with_permissions!([@manage, "admin:dashboard:automation:*"], site_id: site.id),
      master: create_user_with_permissions!(["*"])
    }
  end

  defp issue(actor, site, attrs \\ %{}) do
    HubClient
    |> Ash.Changeset.for_create(:issue, Map.merge(%{name: "ci", group: "read"}, attrs),
      actor: actor,
      tenant: site.id
    )
    |> Ash.create()
  end

  defp issue!(actor, site, attrs \\ %{}) do
    {:ok, client} = issue(actor, site, attrs)
    client
  end

  defp read(actor, site), do: Ash.read!(HubClient, actor: actor, tenant: site.id)

  defp update(client, action, attrs, actor),
    do:
      client
      |> Ash.Changeset.for_update(action, attrs, actor: actor, tenant: client.site_id)
      |> Ash.update()

  defp keys(client_id),
    do:
      HubKey
      |> Ash.Query.filter(client_id == ^client_id)
      |> Ash.read!(authorize?: false)

  test "a key another tab revoked since it was read keeps why", ctx do
    client = issue!(ctx.maker, ctx.site)
    assert {:ok, _revoked} = update(client, :revoke, %{why: "First"}, ctx.manager)

    assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
             update(client, :revoke, %{why: "Again"}, ctx.manager)

    assert [%{revoked_why: "First"}] = read(ctx.manager, ctx.site)
  end

  describe "a new key" do
    test "comes back once in clear; its own row keeps a hash, the client its first 12 letters",
         ctx do
      client = issue!(ctx.maker, ctx.site)
      token = client.__metadata__.token
      id = client.id

      assert token =~ ~r/\Amhub_[0-9A-Za-z]{60,70}_[0-9A-Za-z]{1,6}\z/
      assert [%HubKey{retires_at: nil}] = keys(client.id)
      assert %HubClient{id: ^id} = hub_key_client(token)
      assert client.prefix == String.slice(token, 0, 12)
      assert client.read_only and client.kind == :key
      assert client.user_id == ctx.maker.id and client.made_by_id == ctx.maker.id
      assert DateTime.diff(client.ends_at, DateTime.utc_now(), :day) in 89..90

      [stored] = Ash.read!(HubClient, authorize?: false, tenant: ctx.site.id)
      refute Map.has_key?(stored.__metadata__, :token)
      refute stored |> Map.from_struct() |> Map.values() |> Enum.member?(token)
    end

    test "is never broadcast: the made and the rotated key leave no clear key on PubSub",
         ctx do
      for event <- ~w(created updated),
          do:
            Phoenix.PubSub.subscribe(
              MishkaCmsCore.PubSub,
              "automation:hub_clients:#{ctx.site.id}:#{event}"
            )

      client = issue!(ctx.maker, ctx.site)
      {:ok, rotated} = update(client, :rotate, %{}, ctx.maker)

      for key <- [client, rotated] do
        assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %HubClient{}} = payload}

        refute inspect(payload, limit: :infinity, printable_limit: :infinity) =~
                 key.__metadata__.token

        refute inspect(payload, limit: :infinity, printable_limit: :infinity) =~ "api_key_hash"
      end
    end

    test "is never written to the log when it is made or rotated", ctx do
      log =
        capture_log([level: :debug], fn ->
          client = issue!(ctx.maker, ctx.site)
          {:ok, rotated} = update(client, :rotate, %{}, ctx.maker)
          send(self(), {:tokens, [client.__metadata__.token, rotated.__metadata__.token]})
        end)

      assert_received {:tokens, tokens}
      for token <- tokens, do: refute(log =~ token)
    end

    test "ends within six months at most", ctx do
      assert {:error, %Ash.Error.Invalid{}} = issue(ctx.maker, ctx.site, %{ends_in_days: 181})

      assert DateTime.diff(
               issue!(ctx.maker, ctx.site, %{ends_in_days: 180}).ends_at,
               DateTime.utc_now(),
               :day
             ) in 179..180
    end

    test "is refused to a person without the keys area, and on another site", ctx do
      nobody =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} = issue(nobody, ctx.site)
      assert {:error, _refused} = issue(ctx.maker, ctx.other)
      assert Ash.read!(HubClient, authorize?: false, tenant: ctx.other.id) == []
    end

    test "names a group the hub has, on a site with Automation installed", ctx do
      assert {:error, %Ash.Error.Invalid{}} = issue(ctx.maker, ctx.site, %{group: "nowhere"})

      bare = create_site!()
      person = create_user_with_permissions!([@keys], site_id: bare.id)
      assert {:error, %Ash.Error.Invalid{}} = issue(person, bare)
    end

    test "a site admin makes a key that changes things on their own site; a master on any", ctx do
      writer = issue!(ctx.maker, ctx.site, %{name: "deploy", group: "dev", read_only: false})
      refute writer.read_only
      assert writer.user_id == ctx.maker.id

      assert issue!(ctx.maker, ctx.site, %{name: "reader"}).read_only

      {:ok, master_writer} =
        HubClient
        |> Ash.Changeset.for_create(
          :master_issue,
          %{site_id: ctx.site.id, name: "master-deploy", group: "dev", read_only: false},
          actor: ctx.master
        )
        |> Ash.create()

      refute master_writer.read_only
      assert master_writer.site_id == ctx.site.id and master_writer.user_id == ctx.master.id

      assert {:error, %Ash.Error.Invalid{}} =
               HubClient
               |> Ash.Changeset.for_create(
                 :master_issue,
                 %{site_id: ctx.site.id, name: "x", group: "dev"},
                 actor: ctx.manager
               )
               |> Ash.create()
    end

    test "a person with nothing under admin:dashboard cannot make one, nor a site admin on another site",
         ctx do
      api_only =
        create_user_with_permissions!(["admin:api:automation:hub:keys"], site_id: ctx.site.id)

      :ok = open_to_site_users!(ctx.site.id)

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :read_only}]}} =
               issue(api_only, ctx.site, %{group: "account", read_only: false})

      assert {:error, _refused} = issue(ctx.maker, ctx.other, %{read_only: false})
      assert Ash.read!(HubClient, authorize?: false, tenant: ctx.other.id) == []
    end
  end

  describe "acting as another person" do
    test "takes the manage area; a keys holder acts only as themself", ctx do
      runner =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Invalid{}} = issue(ctx.maker, ctx.site, %{user_id: runner.id})
      assert issue!(ctx.manager, ctx.site, %{user_id: runner.id}).user_id == runner.id
    end

    test "a key that changes things never acts as a site user, whoever makes it", ctx do
      site_user = create_user!(site_id: ctx.site.id)
      :ok = open_to_site_users!(ctx.site.id)
      theirs = %{group: "account", user_id: site_user.id}

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :read_only} = error]}} =
               issue(ctx.manager, ctx.site, Map.put(theirs, :read_only, false))

      assert error.message =~ "Only staff of this site may hold a key that changes things."

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :read_only}]}} =
               HubClient
               |> Ash.Changeset.for_create(
                 :master_issue,
                 %{
                   site_id: ctx.site.id,
                   name: "x",
                   group: "account",
                   user_id: site_user.id,
                   read_only: false
                 },
                 actor: ctx.master
               )
               |> Ash.create()

      assert issue!(ctx.manager, ctx.site, theirs).read_only
      assert Ash.read!(HubClient, authorize?: false, tenant: ctx.site.id) |> length() == 1
    end

    test "a key that changes things acts as staff of the site, made by a manager or a master",
         ctx do
      staff =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      refute issue!(ctx.manager, ctx.site, %{
               name: "by-manager",
               user_id: staff.id,
               read_only: false
             }).read_only

      {:ok, by_master} =
        HubClient
        |> Ash.Changeset.for_create(
          :master_issue,
          %{
            site_id: ctx.site.id,
            name: "by-master",
            group: "dev",
            user_id: staff.id,
            read_only: false
          },
          actor: ctx.master
        )
        |> Ash.create()

      refute by_master.read_only
      assert by_master.user_id == staff.id
    end

    test "rescoping a site user's key to change things is refused, even to a master", ctx do
      site_user = create_user!(site_id: ctx.site.id)
      :ok = open_to_site_users!(ctx.site.id)
      client = issue!(ctx.manager, ctx.site, %{group: "account", user_id: site_user.id})

      for actor <- [ctx.manager, ctx.master] do
        assert {:error, %Ash.Error.Invalid{errors: [%{field: :read_only}]}} =
                 update(client, :change_scope, %{read_only: false, why: "x"}, actor)
      end

      assert Ash.get!(HubClient, client.id, authorize?: false, tenant: ctx.site.id).read_only

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :group, message: message}]}} =
               update(client, :change_scope, %{group: "content", why: "x"}, ctx.manager)

      assert message =~ "is for staff"
    end

    test "never as someone who holds more, of another site, or a master", ctx do
      wider = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      elsewhere =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.other.id)

      for person <- [wider, elsewhere, ctx.master] do
        assert {:error, %Ash.Error.Invalid{}} =
                 issue(ctx.manager, ctx.site, %{user_id: person.id})
      end
    end
  end

  describe "reading keys" do
    test "a person sees their own; the manage area sees the site's; no one sees another site's",
         ctx do
      mine = issue!(ctx.maker, ctx.site)
      theirs = issue!(ctx.manager, ctx.site, %{name: "theirs"})
      other_manager = create_user_with_permissions!([@manage], site_id: ctx.other.id)

      assert [mine.id] == Enum.map(read(ctx.maker, ctx.site), & &1.id)

      assert Enum.sort([mine.id, theirs.id]) ==
               ctx.manager |> read(ctx.site) |> Enum.map(& &1.id) |> Enum.sort()

      assert read(other_manager, ctx.other) == []
      assert {:ok, []} = Ash.read(HubClient, actor: other_manager, tenant: ctx.site.id)
      assert length(read(ctx.master, ctx.site)) == 2
    end

    test "the sign-in's own reads find nothing and its writes are refused for every actor", ctx do
      client = issue!(ctx.maker, ctx.site)
      token = client.__metadata__.token

      for actor <- [ctx.master, ctx.maker] do
        refute match?(
                 {:ok, [_ | _]},
                 HubClient
                 |> Ash.Query.for_read(:sign_in_with_api_key, %{api_key: token},
                   actor: actor,
                   tenant: ctx.site.id
                 )
                 |> Ash.read()
               )

        refute match?(
                 {:ok, [_ | _]},
                 HubClient
                 |> Ash.Query.for_read(:get_by_subject, %{subject: "hub_client?id=#{client.id}"},
                   actor: actor,
                   tenant: ctx.site.id
                 )
                 |> Ash.read()
               )

        assert {:error, %Ash.Error.Forbidden{}} = update(client, :touch, %{}, actor)

        assert {:error, %Ash.Error.Forbidden{}} =
                 update(client, :note_prefix, %{prefix: "x"}, actor)
      end
    end

    test "the strategy is ash_authentication's api_key, with no routes and no tokens" do
      strategy = AshAuthentication.Info.strategy!(HubClient, :api_key)

      assert %AshAuthentication.Strategy.ApiKey{api_key_relationship: :keys} = strategy
      assert AshAuthentication.Strategy.routes(strategy) == []
      refute AshAuthentication.Info.authentication_tokens_enabled?(HubClient)
      assert AshAuthentication.Info.authentication_subject_name!(HubClient) == :hub_client
    end

    test "a person's sign-out passes over the key clients and leaves the session as it was" do
      conn =
        Plug.Test.conn(:get, "/")
        |> Plug.Test.init_test_session(%{"user" => "user?id=someone"})

      assert AshAuthentication.Plug.Helpers.revoke_session_tokens(conn, :mishka_automation,
               resources: [HubClient]
             ) == conn
    end
  end

  describe "rotate, revoke and rescope" do
    test "rotate gives a new key and the old one stops at once, with none of it kept", ctx do
      client = issue!(ctx.maker, ctx.site)
      {:ok, rotated} = update(client, :rotate, %{}, ctx.maker)
      id = client.id

      assert rotated.__metadata__.token != client.__metadata__.token
      assert rotated.prefix == Key.prefix(rotated.__metadata__.token)
      assert is_nil(hub_key_client(client.__metadata__.token))
      assert %HubClient{id: ^id} = hub_key_client(rotated.__metadata__.token)
      assert [%HubKey{retires_at: nil}] = keys(client.id)
    end

    test "rotate with an overlap keeps the old key working until its window ends", ctx do
      client = issue!(ctx.maker, ctx.site)
      {:ok, rotated} = update(client, :rotate, %{overlap_minutes: 30}, ctx.maker)
      id = client.id

      for token <- [client.__metadata__.token, rotated.__metadata__.token],
          do: assert(%HubClient{id: ^id} = hub_key_client(token))

      assert [%HubKey{retires_at: %DateTime{} = retires_at} = old] =
               Enum.filter(keys(id), & &1.retires_at)

      assert DateTime.diff(retires_at, DateTime.utc_now(), :minute) in 29..30

      Ash.Seed.update!(old, %{retires_at: DateTime.add(DateTime.utc_now(), -1, :second)})

      assert is_nil(hub_key_client(client.__metadata__.token))
      assert %HubClient{id: ^id} = hub_key_client(rotated.__metadata__.token)

      {:ok, again} = update(rotated, :rotate, %{overlap_minutes: 30}, ctx.maker)

      assert keys(id) |> Enum.map(& &1.id) |> Enum.member?(old.id) == false,
             "a key whose window passed is deleted on the next rotate"

      assert %HubClient{id: ^id} = hub_key_client(again.__metadata__.token)
    end

    test "rotate takes the site's overlap when it names none, at most 7 days", ctx do
      MishkaCmsCore.Settings.put("automation.hub.rotate_overlap_minutes", 45,
        site_id: ctx.site.id
      )

      client = issue!(ctx.maker, ctx.site)

      assert {:error, %Ash.Error.Invalid{}} =
               update(client, :rotate, %{overlap_minutes: 10_081}, ctx.maker)

      {:ok, rotated} = update(client, :rotate, %{}, ctx.maker)
      assert %HubClient{} = hub_key_client(client.__metadata__.token)

      assert [%HubKey{retires_at: retires_at}] = Enum.filter(keys(client.id), & &1.retires_at)
      assert DateTime.diff(retires_at, DateTime.utc_now(), :minute) in 44..45

      {:ok, _stopped} = update(rotated, :rotate, %{overlap_minutes: 0}, ctx.maker)
      assert is_nil(hub_key_client(client.__metadata__.token))
      assert is_nil(hub_key_client(rotated.__metadata__.token))
    end

    test "revoke needs a reason, is for good, and a revoked key is not rotated", ctx do
      client = issue!(ctx.maker, ctx.site)

      assert {:error, %Ash.Error.Invalid{}} = update(client, :revoke, %{}, ctx.maker)
      {:ok, revoked} = update(client, :revoke, %{why: "laptop lost"}, ctx.maker)

      assert revoked.revoked_at && revoked.revoked_why == "laptop lost"
      assert [%HubKey{}] = keys(client.id)
      assert {:error, %Ash.Error.Invalid{}} = update(revoked, :revoke, %{why: "again"}, ctx.maker)
      assert {:error, %Ash.Error.Invalid{}} = update(revoked, :rotate, %{}, ctx.maker)
    end

    test "another person of the site rotates or revokes it only with the manage area", ctx do
      client = issue!(ctx.maker, ctx.site)
      peer = create_user_with_permissions!([@keys], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} = update(client, :revoke, %{why: "x"}, peer)
      assert {:error, %Ash.Error.Forbidden{}} = update(client, :rotate, %{}, peer)
      assert {:ok, _revoked} = update(client, :revoke, %{why: "left the team"}, ctx.manager)
    end

    test "a new key of someone who holds more, or of a master, comes back only to them", ctx do
      wider = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      {:ok, masters} =
        HubClient
        |> Ash.Changeset.for_create(
          :master_issue,
          %{name: "of-a-master", group: "read", site_id: ctx.site.id},
          actor: ctx.master
        )
        |> Ash.create()

      for client <- [issue!(wider, ctx.site), masters] do
        assert {:error, %Ash.Error.Invalid{}} = update(client, :rotate, %{}, ctx.manager)
        assert %HubClient{} = hub_key_client(client.__metadata__.token)
        assert {:ok, _rotated} = update(client, :rotate, %{}, ctx.master)
      end

      assert {:ok, _rotated} =
               ctx.maker
               |> issue!(ctx.site, %{name: "theirs"})
               |> update(:rotate, %{}, ctx.manager)
    end

    test "another group, writes and more calls on the key of someone who holds more are theirs or a master's to give",
         ctx do
      wider = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      client = issue!(wider, ctx.site)

      for given <- [%{group: "content"}, %{read_only: false}, %{calls_a_minute: 61}] do
        given = Map.put(given, :why, "x")
        assert {:error, %Ash.Error.Invalid{}} = update(client, :change_scope, given, ctx.manager)
        assert {:ok, _changed} = update(client, :change_scope, given, ctx.master)
      end

      opened = Ash.get!(HubClient, client.id, authorize?: false, tenant: ctx.site.id)
      held = %{group: opened.group, read_only: true, calls_a_minute: 1, why: "slower"}

      assert {:ok, %{calls_a_minute: 1, read_only: true}} =
               update(opened, :change_scope, held, ctx.manager)

      assert {:ok, _revoked} = update(client, :revoke, %{why: "leaked"}, ctx.manager)
    end

    test "a site's manager never touches another site's key; a master does", ctx do
      elsewhere = create_user_with_permissions!([@keys], site_id: ctx.other.id)
      client = issue!(elsewhere, ctx.other)

      assert {:error, _refused} = update(client, :revoke, %{why: "x"}, ctx.manager)

      assert {:error, _refused} =
               update(client, :change_scope, %{group: "dev", why: "x"}, ctx.manager)

      assert {:ok, %{revoked_at: %DateTime{}}} =
               update(client, :revoke, %{why: "audit"}, ctx.master)
    end

    test "rescoping takes the manage area and a reason; staff of the site open writes", ctx do
      client = issue!(ctx.maker, ctx.site)

      assert {:error, %Ash.Error.Forbidden{}} =
               update(client, :change_scope, %{group: "dev", why: "x"}, ctx.maker)

      {:ok, moved} =
        update(client, :change_scope, %{group: "content", why: "docs work"}, ctx.manager)

      assert moved.group == "content" and moved.scope_why == "docs work"

      assert {:ok, %{read_only: false} = opened} =
               update(moved, :change_scope, %{read_only: false, why: "edits"}, ctx.manager)

      assert {:ok, %{read_only: true} = closed} =
               update(opened, :change_scope, %{read_only: true, why: "done"}, ctx.manager)

      assert {:ok, %{read_only: false}} =
               update(closed, :change_scope, %{read_only: false, why: "deploys"}, ctx.master)
    end

    test "rescoping to writes is refused to a person with nothing under admin:dashboard, and on another site",
         ctx do
      client = issue!(ctx.maker, ctx.site)

      api_manager =
        create_user_with_permissions!(["admin:api:automation:hub:manage"], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :read_only}]}} =
               update(client, :change_scope, %{read_only: false, why: "x"}, api_manager)

      other_manager = create_user_with_permissions!([@manage], site_id: ctx.other.id)

      assert {:error, _refused} =
               update(client, :change_scope, %{read_only: false, why: "x"}, other_manager)

      assert Ash.get!(HubClient, client.id, authorize?: false, tenant: ctx.site.id).read_only
    end
  end

  describe "a key's name" do
    test "is one live key's on a site: the same name again is refused there", ctx do
      issue!(ctx.maker, ctx.site, %{name: "deploy"})

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :name} = error]}} =
               issue(ctx.manager, ctx.site, %{name: "deploy"})

      assert Exception.message(error) =~ "A key with this name exists."
    end

    test "may be another site's, a revoked key's, or an agent's sign-in's", ctx do
      first = issue!(ctx.maker, ctx.site, %{name: "deploy"})
      elsewhere = create_user_with_permissions!([@keys], site_id: ctx.other.id)

      assert issue!(elsewhere, ctx.other, %{name: "deploy"}).name == "deploy"

      {:ok, _revoked} = update(first, :revoke, %{why: "laptop lost"}, ctx.maker)
      assert issue!(ctx.maker, ctx.site, %{name: "deploy"}).name == "deploy"

      assert {:ok, %{kind: :agent}} =
               HubClient
               |> Ash.Changeset.for_create(
                 :sign_in,
                 %{
                   name: "deploy",
                   group: "read",
                   read_only: true,
                   sign_in: Ash.UUIDv7.generate(),
                   oauth_client: "https://agent.example.com/client.json",
                   user_id: ctx.maker.id,
                   made_by_id: ctx.maker.id
                 },
                 authorize?: false,
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end

    test "stays a rotated key's own", ctx do
      client = issue!(ctx.maker, ctx.site, %{name: "deploy"})
      assert {:ok, %{name: "deploy"}} = update(client, :rotate, %{}, ctx.maker)
    end
  end

  describe "the end" do
    test "a key that ends within 14 days tells its maker once; a later one tells nobody", ctx do
      soon = issue!(ctx.maker, ctx.site, %{name: "soon", ends_in_days: 10})
      _later = issue!(ctx.maker, ctx.site, %{name: "later", ends_in_days: 60})

      AshOban.Test.schedule_and_run_triggers({HubClient, :remind_end})
      AshOban.Test.schedule_and_run_triggers({HubClient, :remind_end})

      assert [%{metadata: %{"hub_client_id" => id}}] =
               Notification
               |> Ash.Query.filter(
                 user_id == ^ctx.maker.id and type == "automation:hub:key_ending"
               )
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert id == soon.id
    end
  end
end
