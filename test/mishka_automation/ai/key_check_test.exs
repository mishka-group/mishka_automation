# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.KeyCheckTest do
  @moduledoc """
  The one listing call that checks a typed key before it is sealed
  (`MishkaAutomation.AI.Hooks.KeyCheck`): its path and its key header on each wire, what each
  answer means (a list, no list, a slow down, a refusal, another error, no answer), a typed
  address inside the network refused before any call, no key in a sentence, and its span; and
  the event itself, where a plugin's answer decides whether the key window seals the key.
  """
  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.{Connection, Events}
  alias MishkaAutomation.Settings.{ProviderKeys, Providers}

  defmodule OurList do
    @moduledoc false
    def call(%{checked: nil} = data),
      do: {:reply, %{data | checked: {:refused, "This key is not on our list."}}}

    def call(data), do: {:reply, data}
  end

  @key "sk-test-not-a-real-key-0420"

  defp checked(attrs) do
    data = Map.merge(%{wire: nil, base_url: nil, headers: %{}, key: @key, checked: nil}, attrs)
    {:reply, %{checked: checked}} = KeyCheck.call(data)
    checked
  end

  defp answer(status, body \\ %{"data" => []}) do
    test = self()

    Req.Test.stub(KeyCheck, fn conn ->
      send(test, {:asked, conn.method, conn.host, conn.request_path, Map.new(conn.req_headers)})
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)
    end)
  end

  test "each wire lists its models at its own path, signed its own way" do
    answer(200)

    assert checked(%{kind: "anthropic"}) == :ok

    assert_receive {:asked, "GET", "api.anthropic.com", "/v1/models",
                    %{"x-api-key" => @key, "anthropic-version" => _version} = headers}

    assert headers["user-agent"] =~ "mishka-automation/"

    assert checked(%{kind: "openai"}) == :ok

    assert_receive {:asked, "GET", "api.openai.com", "/v1/models",
                    %{"authorization" => "Bearer " <> @key}}

    assert checked(%{kind: "google"}) == :ok

    assert_receive {:asked, "GET", "generativelanguage.googleapis.com", "/v1beta/models",
                    %{"x-goog-api-key" => @key}}
  end

  test "a typed address and wire are used, with the row's extra headers" do
    answer(200)

    assert checked(%{
             kind: "openai_compatible",
             base_url: "https://localhost:4321/v1/",
             wire: :openai_chat,
             headers: %{"x-region" => "eu-west"}
           }) == :ok

    assert_receive {:asked, "GET", "localhost", "/v1/models",
                    %{"x-region" => "eu-west", "authorization" => "Bearer " <> @key}}
  end

  test "no list there, or a slow down, does not refuse the key" do
    for status <- [404, 405, 429] do
      answer(status)
      assert checked(%{kind: "anthropic"}) == :ok
    end
  end

  test "a server with no list of its models says so beside the key it takes" do
    for {status, listed?} <- [{404, false}, {405, false}, {429, nil}, {200, nil}] do
      answer(status)

      data = %{
        kind: "anthropic",
        wire: nil,
        base_url: nil,
        headers: %{},
        key: @key,
        checked: nil
      }

      assert {:reply, %{checked: :ok} = answered} = KeyCheck.call(data)
      assert answered[:listed?] == listed?
    end
  end

  test "a refused key, another error and no answer each say why, without the key" do
    answer(401)
    assert checked(%{kind: "anthropic"}) == {:refused, "The provider refused the key."}

    answer(403)
    assert {:refused, _sentence} = checked(%{kind: "openai"})

    answer(500, %{"error" => %{"message" => "Bad key #{@key}"}})
    assert {:error, sentence} = checked(%{kind: "openai"})
    assert unmarked(sentence) =~ "The provider answered 500: Bad key [key]"
    refute sentence =~ @key

    Req.Test.stub(KeyCheck, &Req.Test.transport_error(&1, :timeout))
    assert {:error, late} = checked(%{kind: "openai"})
    # a slow machine adds how long it took ("after 1 second"); call_parts_test holds those words
    assert unmarked(late) =~ ~r/^The connection to the provider timed out\b/

    Req.Test.stub(KeyCheck, &Req.Test.transport_error(&1, :econnrefused))
    assert {:error, failed} = checked(%{kind: "openai"})
    assert unmarked(failed) =~ "The provider could not answer: "
  end

  test "a typed address inside the network is refused before any call" do
    answer(200)

    assert {:error, sentence} =
             checked(%{kind: "openai_compatible", base_url: "https://10.0.0.5/v1"})

    assert sentence =~ "inside this network"
    refute_received {:asked, _method, _host, _path, _headers}
  end

  test "an address inside the network says what the host must allow, and where" do
    answer(200)

    for key <- [nil, @key] do
      assert {:error, sentence} =
               checked(%{
                 kind: "openai_compatible",
                 base_url: "http://127.0.0.1:9999/v1",
                 key: key
               })

      assert unmarked(sentence) ==
               "The address points inside this network, and this server does not allow it. Whoever runs the server allows it by adding \"127.0.0.1\" to private_hosts of MishkaAutomation.AI.Auth in its config, and starting it again."
    end

    refute_received {:asked, _method, _host, _path, _headers}
  end

  test "an address with no key is asked unsigned, and refused when it asks for a key" do
    keyless = %{kind: "openai_compatible", base_url: "http://localhost:9999/v1", key: nil}
    answer(200)
    assert checked(keyless) == :ok
    assert_receive {:asked, "GET", "localhost", "/v1/models", headers}
    refute is_map_key(headers, "authorization")

    answer(401)
    assert {:refused, sentence} = checked(keyless)
    assert unmarked(sentence) == "This address asks for a key. Paste its key, then save it again."

    Req.Test.stub(KeyCheck, &Req.Test.transport_error(&1, :econnrefused))
    assert {:error, failed} = checked(keyless)
    assert unmarked(failed) =~ "The provider could not answer: "
  end

  test "no key and no address, or a key already checked, is passed on as it is" do
    data = %{kind: "anthropic", key: nil, checked: nil}
    assert KeyCheck.call(data) == {:reply, data}
    data = %{kind: "anthropic", key: @key, checked: :ok}
    assert KeyCheck.call(data) == {:reply, data}
  end

  test "it is a span with the kind and the outcome, never the key" do
    answer(401)
    test = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      KeyCheck.event() ++ [:stop],
      fn _event, _measurements, metadata, _config -> send(test, {:spanned, metadata}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    checked(%{kind: "anthropic"})
    assert_receive {:spanned, %{kind: "anthropic", outcome: :refused} = metadata}
    refute inspect(metadata) =~ @key
  end

  describe "the event that checks a key" do
    setup do
      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      %{site: site, admin: admin}
    end

    test "a plugin's refusal keeps the key window from sealing anything", ctx do
      plug_in(Events.model_key_check(), OurList, %{priority: 10})
      answer(200)

      assert {:error, {:key_refused, "This key is not on our list."}} =
               ProviderKeys.save(ctx.admin, ctx.site.id, %{
                 provider: "anthropic",
                 face: "key",
                 key: @key,
                 unattended: true
               })

      refute_received {:asked, _method, _host, _path, _headers}
      assert %{row: nil} = Providers.find(ctx.site.id, "anthropic")
      assert Ash.read!(Connection, authorize?: false, tenant: ctx.site.id) == []
    end

    test "a key the provider takes is sealed and its models listed", ctx do
      answer(200)

      assert {:ok, %{slug: "anthropic", tested: true}} =
               ProviderKeys.save(ctx.admin, ctx.site.id, %{
                 provider: "anthropic",
                 face: "key",
                 key: @key,
                 unattended: true
               })

      assert_received {:asked, "GET", "api.anthropic.com", "/v1/models", _headers}
      assert %{on?: true, models: [_ | _]} = Providers.find(ctx.site.id, "anthropic")
    end
  end
end
