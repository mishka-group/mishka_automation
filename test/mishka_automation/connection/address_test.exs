# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.AddressTest do
  @moduledoc """
  The secret of a connection goes over https only, for every kind of the catalogue and one of another
  extension: as it is saved, as it is tested, and as a step, a memory run, a model call and a request
  of the kind's own use it, one saved before included. A redirect takes no secret with it.
  """
  # The kinds of an extension and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Connection.Address
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  doctest Address, import: true

  @host "93.184.215.14"
  @https "https://" <> @host
  @http "http://" <> @host
  @secret "a-long-secret-1"
  @options %{"basic" => %{"user" => "shop"}}

  defmodule OwnCheck do
    @moduledoc "A kind of another extension: a header of its own, and a test of its own."
    use MishkaAutomation.ConnectionKind,
      key: "test_extension.own_check",
      label: "A ticket",
      summary: "A ticket in a header of each request.",
      sends?: true

    @impl true
    def attach(req, _settings, secret), do: Req.Request.put_header(req, "x-ticket", secret)

    # It asks where it likes, not through the connection's address.
    @impl true
    def check(_connection, attach) do
      case Net.request(%{method: "GET", url: "http://93.184.215.14/me", attach: attach}) do
        {:ok, %{status: status}} -> %{outcome: :answered, status: status, message: nil}
        {_refused, why} -> %{outcome: :failed, status: nil, message: why}
      end
    end
  end

  defmodule Kinds do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:connection_kinds"

    @impl true
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [OwnCheck]}}
  end

  setup :set_req_test_to_shared
  setup :automation_site

  setup do
    plug_in(:connection_kinds, Kinds)
    answers!(fn conn -> Req.Test.json(conn, %{"ok" => true}) end)
    :ok
  end

  # What leaves the site: how, where to, and whether the secret is in it.
  defp answers!(answer) do
    test = self()

    stub_net(fn conn ->
      signed? = Enum.any?(conn.req_headers, fn {_name, value} -> holds?(value) end)
      send(test, {:left, conn.scheme, conn.host, conn.request_path, signed?})
      answer.(conn)
    end)
  end

  defp holds?("Basic " <> code), do: Base.decode64!(code) =~ @secret
  defp holds?(value), do: value =~ @secret

  defp sent do
    for module <- Plugins.all(:connection_kinds),
        Plugins.values(module).sends?,
        do: Plugins.key(module)
  end

  defp create(ctx, kind, attrs \\ %{}) do
    %{name: "To " <> kind, kind: kind, base_url: @https, secret: @secret}
    |> Map.put(:options, Map.get(@options, kind, %{}))
    |> Map.merge(attrs)
    |> MishkaAutomation.create_connection(opts(ctx))
  end

  # As one saved before https was asked for.
  defp old!(ctx, kind),
    do: ctx |> create(kind) |> elem(1) |> Ash.Seed.update!(%{base_url: @http})

  defp health(connection, ctx),
    do: MishkaAutomation.get_connection!(connection.id, opts(ctx) ++ [load: [:health]])

  defp said(%{errors: errors}, field),
    do: Enum.find_value(errors, &(&1.field == field && unmarked(&1.message)))

  defp config!(key, value) do
    before = Application.fetch_env(:mishka_automation, key)
    Application.put_env(:mishka_automation, key, value)

    on_exit(fn ->
      case before do
        {:ok, old} -> Application.put_env(:mishka_automation, key, old)
        :error -> Application.delete_env(:mishka_automation, key)
      end
    end)
  end

  test "the catalogue has the kinds these tests go over" do
    assert ~w(api_key basic bearer github test_extension.own_check) -- sent() == []
  end

  test "an http address is refused as it is saved, for every kind and every actor", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    for kind <- sent() do
      assert {:error, error} = create(ctx, kind, %{base_url: @http, check: true})

      assert {kind, said(error, :base_url)} ==
               {kind, "Only https: a secret is never sent in the clear."}

      assert {:error, error} =
               MishkaAutomation.Connection
               |> Ash.Changeset.for_create(
                 :master_create,
                 %{
                   name: "Master's",
                   kind: kind,
                   options: Map.get(@options, kind, %{}),
                   base_url: "HTTP://" <> @host,
                   secret: @secret,
                   site_id: ctx.site.id
                 },
                 actor: master
               )
               |> Ash.create()

      assert said(error, :base_url) =~ "Only https"

      {:ok, saved} = create(ctx, kind)

      assert {:error, error} =
               MishkaAutomation.update_connection(
                 saved,
                 %{base_url: @http, secret: @secret},
                 opts(ctx)
               )

      assert said(error, :base_url) =~ "Only https"
    end

    refute_received {:left, _scheme, _host, _path, _signed?}
  end

  test "one saved before fails its test with the reason, and nothing leaves", ctx do
    for kind <- sent() do
      tested = ctx |> old!(kind) |> MishkaAutomation.test_connection!(opts(ctx))
      assert {kind, tested.__metadata__.test.outcome} == {kind, :failed}

      read = health(tested, ctx)
      assert {read.health, read.taken_at} == {:failed, nil}
      assert unmarked(read.failed_why) =~ "has no https"
    end

    refute_received {:left, _scheme, _host, _path, _signed?}
  end

  test "one saved before may be renamed and paused, and takes no new secret", ctx do
    old = old!(ctx, "bearer")
    paused = MishkaAutomation.update_connection!(old, %{name: "Old one", paused: true}, opts(ctx))
    assert paused.paused_at

    assert {:error, error} =
             MishkaAutomation.update_connection(old, %{secret: "another-secret-2"}, opts(ctx))

    assert said(error, :base_url) =~ "Only https"

    # The secret went in the clear before: the new address asks for it again.
    assert {:error, error} =
             MishkaAutomation.update_connection(old, %{base_url: @https}, opts(ctx))

    assert said(error, :secret) =~ "Paste its secret again"
  end

  @tag :capture_log
  test "no step, memory run or model call uses one saved before", ctx do
    for kind <- sent() do
      old = old!(ctx, kind)
      name = to_string(old.name)

      run = asked!(ctx, name)
      assert {kind, run.state} == {kind, :failed}
      assert unmarked(run.error) =~ "a secret is never sent in the clear"

      assert {:error, :in_the_clear, _why} = Sign.for_memory(ctx.site.id, name)
      assert {:error, :in_the_clear, _why} = Sign.for_model(ctx.site.id, name)
      assert {:error, :in_the_clear, _why} = Sign.address_of(old, "/orders")
    end

    refute_received {:left, _scheme, _host, _path, _signed?}
  end

  defp asked!(ctx, name) do
    draft = %{
      "meta" => %{"name" => "Ask"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "http",
          "name" => "Ask",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"connection" => name, "url" => "/orders", "method" => "GET"}
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "a kind that asks an http address itself is refused before its secret leaves", ctx do
    {:ok, connection} = create(ctx, "test_extension.own_check")
    tested = MishkaAutomation.test_connection!(connection, opts(ctx))

    assert %{outcome: :failed, message: why} = tested.__metadata__.test
    assert why =~ "Only https"
    refute_received {:left, _scheme, _host, _path, _signed?}
  end

  test "a redirect to http or to another host takes no secret with it", ctx do
    for kind <- sent(), to <- [@http <> "/there", "https://93.184.215.15/there"] do
      answers!(fn
        %{request_path: "/there"} = conn -> Req.Test.json(conn, %{})
        conn -> conn |> Plug.Conn.put_resp_header("location", to) |> Plug.Conn.send_resp(302, "")
      end)

      {:ok, connection} = create(ctx, kind, %{name: "R#{System.unique_integer([:positive])}"})
      {:ok, %{attach: attach}} = Sign.for_memory(ctx.site.id, to_string(connection.name))
      {:ok, _answer} = Net.request(%{method: "GET", url: @https <> "/here", attach: attach})

      assert_received {:left, :https, @host, "/here", true}
      assert_received {:left, _scheme, _host, "/there", signed?}
      assert {kind, to, signed?} == {kind, to, false}
    end
  end

  test "the hosts named by whoever runs the server take a secret over http", ctx do
    config!(Address, private_hosts: [@host])
    assert {:ok, connection} = create(ctx, "bearer", %{base_url: @http})
    _tested = MishkaAutomation.test_connection!(connection, opts(ctx))
    assert_received {:left, :http, @host, _path, true}
    assert %{health: :ok} = health(connection, ctx)
  end

  test "the machine itself takes one where its own services are allowed" do
    config!(Address, [])
    refute Address.check("http://localhost:4000") == :ok
    config!(:allow_private_hosts, true)

    for url <- ["http://localhost:4000", "http://127.0.0.1", "http://[::1]:4000"],
        do: assert({url, Address.check(url)} == {url, :ok})

    for url <- [
          "http://localhost.example",
          "http://localhost@example.com",
          "http://10.0.0.7",
          "ftp://localhost",
          "localhost",
          ""
        ],
        do: assert({:error, _why} = Address.check(url))
  end

  test "health: not tested, failed with its reason, refused, taken, and a new secret starts over",
       ctx do
    {:ok, connection} = create(ctx, "bearer")
    read = fn -> health(connection, ctx) end
    test = fn -> MishkaAutomation.test_connection!(read.(), opts(ctx)) end
    assert read.().health == :untested

    answers!(&Req.Test.transport_error(&1, :nxdomain))
    test.()
    assert %{health: :failed, failed_why: why} = read.()
    assert unmarked(why) =~ "could not be reached"

    # A call that says nothing keeps it; one that was taken proves the secret.
    MishkaAutomation.connection_used!(read.(), nil, authorize?: false)
    assert read.().health == :failed
    MishkaAutomation.connection_used!(read.(), false, authorize?: false)
    assert %{health: :ok, failed_why: nil} = read.()

    answers!(&Plug.Conn.send_resp(&1, 401, ""))
    test.()
    assert read.().health == :refused

    answers!(&Req.Test.json(&1, %{}))
    test.()
    assert read.().health == :ok

    MishkaAutomation.update_connection!(read.(), %{description: "The shop"}, opts(ctx))
    assert read.().health == :ok
    MishkaAutomation.update_connection!(read.(), %{secret: "another-secret-2"}, opts(ctx))
    assert read.().health == :untested
  end

  test "a token that did not come whole is refused at its field, a password may hold spaces",
       ctx do
    for kind <- ~w(bearer github),
        broken <- ["two words-here", "over\ntwo-lines", "a\u00A0wide-space"] do
      assert {:error, error} = create(ctx, kind, %{secret: broken})
      assert said(error, :secret) =~ "has a space or a line break"
    end

    assert {:error, error} = create(ctx, "basic", %{secret: "over\ntwo-lines"})
    assert said(error, :secret) =~ "has a line break"
    assert {:ok, _saved} = create(ctx, "basic", %{secret: "correct horse battery"})
    assert {:ok, _saved} = create(ctx, "api_key", %{secret: "  Token abc-def-1234 \n"})
  end
end
