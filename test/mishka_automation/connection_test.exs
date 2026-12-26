# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionTest do
  @moduledoc """
  A connection (`MishkaAutomation.Connection`): saved once per site with its secret sealed, its
  name unique whatever its case, its kind's own answers built, an address for a kind that is sent;
  a secret can be replaced and never read; only the settings area writes one, a workflow builder
  reads the names, and another site sees nothing. Another extension adds a way to sign in.
  """
  # One test registers a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Connection, Plugins}
  alias MishkaAutomationWeb.Settings.Parts
  alias MishkaCmsCore.Sidebar.Counts

  @base "https://api.shipping.example"

  defmodule Signed do
    @moduledoc false
    use MishkaAutomation.ConnectionKind,
      key: "test_extension.signed",
      label: "A signed request",
      summary: "Signs the body of each request.",
      sends?: true

    @impl true
    def attach(req, _settings, secret),
      do: Req.Request.append_request_steps(req, sign: &sign(&1, secret))

    defp sign(request, secret),
      do: Req.Request.put_header(request, "x-signature", secret <> ":" <> request.body)
  end

  defmodule SignedKinds do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:connection_kinds"

    @impl true
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Signed]}}
  end

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: site.id)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp create(ctx, attrs) do
    %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: "a-long-secret-1"}
    |> Map.merge(attrs)
    |> MishkaAutomation.create_connection(ctx.opts)
  end

  defp message(%{errors: errors}, field),
    do: Enum.find_value(errors, &(&1.field == field && &1.message))

  test "the secret is sealed, never public, and opened only for a request", ctx do
    {:ok, connection} = create(ctx, %{base_url: @base <> "/"})

    assert connection.base_url == @base
    assert connection.options == %{"header" => "X-Api-Key"}
    refute connection.sealed_secret =~ "a-long-secret-1"
    refute :sealed_secret in Enum.map(Ash.Resource.Info.public_attributes(Connection), & &1.name)
    assert Ash.Resource.Info.attribute(Connection, :sealed_secret).sensitive?
    refute inspect(connection) =~ "a-long-secret-1"
  end

  test "each answer is checked under its field", ctx do
    {:ok, _first} = create(ctx, %{})

    assert {:error, error} = create(ctx, %{name: "warehouse api"})
    assert message(error, :name) == "A connection with this name exists."

    assert {:error, error} = create(ctx, %{name: "Short", secret: "short"})
    assert message(error, :secret) =~ "too short for a secret"

    # A model provider's key window names the secret a key (#264).
    assert {:error, error} =
             %{name: "Short key", kind: "api_key", base_url: @base, secret: "short"}
             |> MishkaAutomation.create_connection(
               Keyword.put(ctx.opts, :context, %{secret_noun: :key})
             )

    assert unmarked(message(error, :secret)) == "This looks too short for a key."

    assert {:error, error} = create(ctx, %{name: "No address", base_url: "api.example"})
    assert message(error, :base_url) =~ "An address like"

    assert {:error, error} = create(ctx, %{name: "Odd", kind: "nope"})
    assert message(error, :kind) =~ "Choose how it signs in"

    assert {:error, error} = create(ctx, %{name: "Old", kind: "basic"})
    assert message(error, :options)

    assert {:ok, hook} = create(ctx, %{name: "Help desk", kind: "webhook_secret"})
    assert is_nil(hook.base_url)
  end

  test "a saved secret stays with its host: another one asks for it again", ctx do
    {:ok, connection} = create(ctx, %{})
    update = &MishkaAutomation.update_connection(connection, &1, ctx.opts)

    for moved <- ["https://elsewhere.example", @base <> ":8443"] do
      assert {:error, error} = update.(%{base_url: moved})

      assert unmarked(message(error, :secret)) ==
               "The address is another one now. Paste its secret again."
    end

    assert {:ok, moved} = update.(%{base_url: @base <> "/v2"})
    assert moved.sealed_secret == connection.sealed_secret

    assert {:ok, %{base_url: "https://elsewhere.example"}} =
             MishkaAutomation.update_connection(
               moved,
               %{base_url: "https://elsewhere.example", secret: "a-new-secret-3"},
               ctx.opts
             )
  end

  test "a secret is replaced, never read; ends, pauses and comes back", ctx do
    {:ok, connection} = create(ctx, %{})
    sealed = connection.sealed_secret

    kept = MishkaAutomation.update_connection!(connection, %{description: "Stock"}, ctx.opts)
    assert kept.sealed_secret == sealed

    replaced = MishkaAutomation.update_connection!(kept, %{secret: "another-secret-2"}, ctx.opts)
    refute replaced.sealed_secret == sealed

    ending = MishkaAutomation.update_connection!(replaced, %{ends_in: "30"}, ctx.opts)
    assert DateTime.diff(ending.ends_at, DateTime.utc_now(), :day) in 29..30

    health = fn record -> Ash.load!(record, :health, ctx.opts).health end
    assert health.(ending) == :untested

    ending = ending |> MishkaAutomation.connection_used!(false, authorize?: false)
    assert health.(ending) == :ok

    assert health.(
             Ash.Seed.update!(ending, %{ends_at: DateTime.add(DateTime.utc_now(), 3, :day)})
           ) == :ends_soon

    paused = MishkaAutomation.update_connection!(ending, %{paused: true}, ctx.opts)
    assert health.(paused) == :paused

    back =
      MishkaAutomation.update_connection!(paused, %{paused: false, ends_in: "never"}, ctx.opts)

    assert health.(back) == :ok
    assert is_nil(back.ends_at)
  end

  test "its slug is made from its name, unique in its site, and kept on a rename", ctx do
    {:ok, first} = create(ctx, %{})
    assert first.slug == "warehouse-api"

    {:ok, twin} = create(ctx, %{name: "Warehouse-API"})
    assert twin.slug == "warehouse-api-2"

    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    {:ok, theirs} = create(%{ctx | opts: [actor: admin, tenant: other.id]}, %{})
    assert theirs.slug == "warehouse-api"

    renamed = MishkaAutomation.update_connection!(first, %{name: "Stock API"}, ctx.opts)
    assert {to_string(renamed.name), renamed.slug} == {"Stock API", "warehouse-api"}

    assert {:ok, %{id: id}} =
             MishkaAutomation.get_connection_by_slug("warehouse-api", ctx.opts)

    assert id == first.id

    assert {:error, _not_here} =
             MishkaAutomation.get_connection_by_slug("warehouse-api-2",
               actor: admin,
               tenant: other.id
             )
  end

  test "the settings area writes; a workflow builder reads the names; another site sees nothing",
       ctx do
    {:ok, _connection} = create(ctx, %{})

    builder =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    as_builder = [actor: builder, tenant: ctx.site.id]

    assert [%{name: name}] = MishkaAutomation.list_connections!(as_builder)
    assert to_string(name) == "Warehouse API"
    assert {:error, %Ash.Error.Forbidden{}} = create(%{ctx | opts: as_builder}, %{name: "Mine"})

    nobody = create_user_with_permissions!([], site_id: ctx.site.id)
    assert MishkaAutomation.list_connections!(actor: nobody, tenant: ctx.site.id) == []

    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert MishkaAutomation.list_connections!(actor: stranger, tenant: other.id) == []

    assert MishkaAutomation.list_connections!(actor: stranger, tenant: ctx.site.id) == []
  end

  test "another extension adds a way to sign in", ctx do
    plug_in(:connection_kinds, SignedKinds)

    assert {:ok, Signed} = Plugins.fetch(:connection_kinds, "test_extension.signed")
    {:ok, _api} = create(ctx, %{})
    assert {:ok, connection} = create(ctx, %{name: "Signed", kind: "test_extension.signed"})
    assert connection.options == %{}

    sendable = MishkaAutomation.list_sendable_connections!(tenant: ctx.site.id, actor: ctx.admin)
    assert Enum.map(sendable, &to_string(&1.name)) == ["Signed", "Warehouse API"]

    echo = fn conn ->
      Req.Test.json(conn, %{"signature" => Plug.Conn.get_req_header(conn, "x-signature")})
    end

    req = Req.new(url: "https://shipping.test/", method: :post, body: "hi", plug: echo)

    assert %{"signature" => ["a-secret:hi"]} =
             Req.request!(Signed.attach(req, nil, "a-secret")).body
  end

  test "the Settings menu reads the count from memory, put on every create and remove", ctx do
    ref = watch_telemetry([[:mishka_cms, :automation_connection, :counted]])

    site_id = ctx.site.id
    assert Parts.connection_count(%{site_id: site_id}) == 0
    assert_received {_event, ^ref, %{connections: 0}, %{site_id: ^site_id}}

    {:ok, first} = create(ctx, %{})
    {:ok, _second} = create(ctx, %{name: "Mail API"})
    assert_received {_event, ^ref, %{connections: 1}, %{site_id: ^site_id}}
    assert_received {_event, ^ref, %{connections: 2}, %{site_id: ^site_id}}
    assert Counts.for_viewer(site_id)["automation.connections"] == {2, :plain}

    :ok = MishkaAutomation.destroy_connection(first, ctx.opts)
    assert_received {_event, ^ref, %{connections: 1}, %{site_id: ^site_id}}

    Counts.put("automation.connections", 7, :plain, site_id)
    assert Parts.connection_count(%{site_id: site_id}) == 7
    refute_received {_event, ^ref, _measures, _meta}
  end
end
