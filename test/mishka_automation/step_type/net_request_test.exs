# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.NetRequestTest do
  @moduledoc """
  How a step's request travels (`MishkaAutomation.StepType.Net`, #285): over real TCP and TLS to a
  server on this machine for where it connects and how much it reads, and through the suite's
  `Req.Test` stub for the redirects it follows. Names are answered by a resolver of the test, so
  nothing asks DNS and nothing leaves the machine.
  """
  # The resolver, the ceiling and the way out are the node's config.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.StepType.Net
  alias MishkaAutomation.Test.Helpers.Http

  @public {93, 184, 215, 14}

  # `names` by host, an address or a list of them; every lookup is told to the test.
  defp resolve!(names) do
    test = self()

    env!(:resolver, fn host, family ->
      send(test, {:resolved, to_string(host), family})

      case {family, names[to_string(host)]} do
        {:inet, addresses} when is_list(addresses) -> {:ok, addresses}
        _none -> {:error, :nxdomain}
      end
    end)
  end

  defp env!(key, value) do
    before = Application.fetch_env(:mishka_automation, key)
    Application.put_env(:mishka_automation, key, value)

    on_exit(fn ->
      case before do
        {:ok, old} -> Application.put_env(:mishka_automation, key, old)
        :error -> Application.delete_env(:mishka_automation, key)
      end
    end)
  end

  defp get(url, more \\ %{}), do: Net.request(Map.merge(%{method: "GET", url: url}, more))

  describe "over the wire" do
    setup do
      env!(:req_options, [])
      env!(:allow_private_hosts, true)
      resolve!(%{"shop.example" => [{127, 0, 0, 1}]})
      :ok
    end

    test "it connects to the address the check answered, looked up once, and names the host" do
      test = self()

      port =
        Http.listen!(fn request ->
          send(test, {:asked, request})
          {200, [{"content-type", "application/json"}], ~s({"ok":true})}
        end)

      # No DNS knows a name under .example: only the checked address can have been used.
      assert {:ok, %{status: 200, body: %{"ok" => true}}} =
               get("http://shop.example:#{port}/a?b=1", %{
                 method: "POST",
                 body: "hello",
                 headers: %{"x-shop" => "blue"}
               })

      assert_received {:asked, %{method: "POST", path: "/a?b=1", body: "hello"} = asked}
      assert asked.headers["host"] == "shop.example:#{port}"
      assert asked.headers["x-shop"] == "blue"

      assert_received {:resolved, "shop.example", :inet}
      assert_received {:resolved, "shop.example", :inet6}
      refute_received {:resolved, _host, _family}
    end

    test "a secret goes over https only: over http nothing is sent at all" do
      signed = %{attach: &Req.merge(&1, auth: {:bearer, "t0ken"})}
      test = self()

      open =
        Http.listen!(fn request ->
          send(test, {:asked, request})
          {200, [], "ok"}
        end)

      assert {:refused, sentence} = get("http://shop.example:#{open}/", signed)
      assert unmarked(sentence) == "Only https: a secret is never sent in the clear."
      refute_received {:asked, _request}

      %{port: port, cacerts: cacerts} = Http.listen_tls!(~c"shop.example")
      env!(:req_options, connect_options: [transport_opts: [cacerts: cacerts]])
      assert {:ok, %{status: 200}} = get("https://shop.example:#{port}/", signed)
      assert_receive {:served, ~c"shop.example"}
    end

    test "https checks the certificate and the server name against the host, not the address" do
      %{port: port, cacerts: cacerts} = Http.listen_tls!(~c"shop.example")
      resolve!(%{"shop.example" => [{127, 0, 0, 1}], "other.example" => [{127, 0, 0, 1}]})
      env!(:req_options, connect_options: [transport_opts: [cacerts: cacerts]])

      assert {:ok, %{status: 200, body: "ok"}} = get("https://shop.example:#{port}/")
      assert_receive {:served, ~c"shop.example"}

      ref = watch_telemetry([[:mishka_cms, :automation_request, :stop]])
      log = capture_log(fn -> send(self(), get("https://other.example:#{port}/")) end)
      assert_received {:error, sentence}

      assert unmarked(sentence) ==
               "No secure connection to the server other.example could be made. Its certificate may be too old or for another name."

      assert_received {_event, ^ref, _measurements, %{outcome: :failed, kind: kind}}
      assert kind == "Req.TransportError tls_alert bad_certificate"
      assert log =~ "the request to other.example failed: " <> kind
      refute log =~ "hostname_check_failed"
    end

    test "an answer over the site's ceiling is not read to its end" do
      env!(:ceilings, answer_mb: 1)
      most = String.duplicate("a", 1_000_000)
      headers = [{"content-type", "text/plain"}]
      port = Http.listen!(fn _request -> {:chunked, 200, headers, [most]} end)
      larger = Http.listen!(fn _request -> {:chunked, 200, headers, [most, "a"]} end)

      assert {:ok, %{body: ^most}} = get("http://shop.example:#{port}/")

      assert {:error, sentence} = get("http://shop.example:#{larger}/")
      assert unmarked(sentence) == "The answer is larger than 1 MB, the most a step reads."
    end

    test "an answer sent a letter at a time has the same time in all as any other" do
      port = drip!(100)
      assert {:error, said} = get("http://shop.example:#{port}/", %{timeout_ms: 150})
      assert unmarked(said) == "The server shop.example did not answer in time."
      assert_receive {:dripped, sent} when sent < 100
    end

    test "a server that is not there is a sentence" do
      {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(socket)
      :gen_tcp.close(socket)
      assert {:error, said} = get("http://shop.example:#{port}/")
      assert unmarked(said) == "The server shop.example takes no connection at this address."
    end
  end

  # A server that promises `letters` letters and sends one each 10 ms, until the caller hangs up.
  defp drip!(letters) do
    test = self()
    {:ok, listen} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(listen)

    start_supervised!(
      {Task,
       fn ->
         {:ok, socket} = :gen_tcp.accept(listen)
         {:ok, _request} = :gen_tcp.recv(socket, 0)

         :ok =
           :gen_tcp.send(
             socket,
             "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ncontent-length: #{letters}\r\n\r\n"
           )

         send(test, {:dripped, dripped(socket, letters, 0)})
       end}
    )

    port
  end

  defp dripped(_socket, letters, letters), do: letters

  defp dripped(socket, letters, sent) do
    # Nothing is sent to this process: the wait is the server's pace.
    case {:gen_tcp.recv(socket, 0, 10), :gen_tcp.send(socket, "a")} do
      {{:error, :timeout}, :ok} -> dripped(socket, letters, sent + 1)
      _hung_up -> sent
    end
  end

  test "a server that hangs up, is late or fails otherwise is a sentence with its name" do
    for {reason, sentence} <- [
          closed: "The server shop.example closed the connection without an answer.",
          timeout: "The server shop.example did not answer in time.",
          ehostunreach: "The server shop.example could not be reached.",
          eacces: "The connection to the server shop.example failed."
        ] do
      stub_net(&Req.Test.transport_error(&1, reason))
      assert {:error, said} = get("https://shop.example/")
      assert unmarked(said) == sentence
    end
  end

  test "an answer that cannot be read keeps its words out of the sentence, the log and telemetry" do
    stub_net(fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, "card 4242 of Ada")
    end)

    ref = watch_telemetry([[:mishka_cms, :automation_request, :stop]])
    log = capture_log(fn -> send(self(), get("https://shop.example/?q=ada")) end)
    assert_received {:error, sentence}
    assert unmarked(sentence) == "The answer of the server shop.example could not be read."
    assert_received {_event, ^ref, _measurements, %{outcome: :failed, kind: kind} = metadata}
    assert log =~ "the request to shop.example failed: " <> kind
    for told <- [log, inspect(metadata)], word <- ["4242", "ada", "Ada"], do: refute(told =~ word)
  end

  describe "an IP address in the URL" do
    # Knows no name, as a system whose lookup does not read these spellings.
    setup do: resolve!(%{})

    test "inside this network is refused in any spelling, and never looked up" do
      for host <- ~w(127.0.0.1 127.1 0x7f.1 0x7f000001 0177.0.0.1 2130706433 0xa9fea9fe 10.5
            [::1] [::ffff:7f00:1] [fe80::1] [64:ff9b::a9fe:a9fe]) do
        assert {:refused, sentence} = get("http://#{host}/"), host
        assert sentence =~ "inside this network", host
      end

      refute_received {:resolved, _host, _family}
    end

    test "is the address connected to, never looked up" do
      assert Net.checked_address("http://0x5d.184.215.14/") == {:ok, @public}
      assert Net.checked_address("http://93.184.215.14/") == {:ok, @public}

      assert Net.checked_address("https://[2606:4700::6810:84e5]/") ==
               {:ok, {0x2606, 0x4700, 0, 0, 0, 0, 0x6810, 0x84E5}}

      refute_received {:resolved, _host, _family}
    end

    test "that is not one is a name, looked up and not found" do
      assert {:error, sentence} = get("http://127.0.0.1.5/")
      assert unmarked(sentence) == "The host 127.0.0.1.5 could not be found."
      assert_received {:resolved, "127.0.0.1.5", :inet}
    end
  end

  describe "a redirect" do
    setup do
      resolve!(%{
        "shop.example" => [@public],
        "www.shop.example" => [@public],
        "inside.example" => [{10, 0, 0, 5}],
        "both.example" => [@public, {10, 0, 0, 5}]
      })
    end

    # Answers each path of `moves` with a redirect there, any other with "here"; every request is
    # told to the test.
    defp moves!(moves, status \\ 301) do
      test = self()

      stub_net(fn conn ->
        address = "#{conn.scheme}://#{conn.host}#{conn.request_path}"
        send(test, {:asked, conn.method, address, Map.new(conn.req_headers)})

        case moves[address] do
          nil ->
            Plug.Conn.send_resp(conn, 200, "here")

          to ->
            conn |> Plug.Conn.put_resp_header("location", to) |> Plug.Conn.send_resp(status, "")
        end
      end)
    end

    test "is followed, to a path or another address, each looked up and checked" do
      moves!(%{
        "http://shop.example/a" => "/b",
        "http://shop.example/b" => "https://www.shop.example/c"
      })

      assert {:ok, %{status: 200, body: "here"}} = get("http://shop.example/a")

      for path <- ["http://shop.example/a", "http://shop.example/b"],
          do: assert_received({:asked, "GET", ^path, _headers})

      assert_received {:asked, "GET", "https://www.shop.example/c", _headers}
      assert_received {:resolved, "www.shop.example", :inet}
    end

    test "to another host is not followed by a request that stays, and one to its own host is" do
      moves!(%{
        "http://shop.example/a" => "http://shop.example/b",
        "http://shop.example/b" => "https://www.shop.example/c"
      })

      assert {:ok, %{status: 301}} = get("http://shop.example/a", %{stay: :answer})
      assert {:refused, "Not there."} = get("http://shop.example/a", %{stay: "Not there."})
      assert_received {:asked, "GET", "http://shop.example/b", _headers}
      refute_received {:asked, "GET", "https://www.shop.example/c", _headers}
    end

    test "is followed three times, not more" do
      moves!(for at <- 1..4, into: %{}, do: {"http://shop.example/#{at}", "/#{at + 1}"})

      assert {:ok, %{body: "here"}} = get("http://shop.example/2")
      assert {:error, sentence} = get("http://shop.example/1")
      assert sentence =~ "too many times"
    end

    test "to an address inside this network, or not a web address, is refused and never asked" do
      moves!(%{
        "http://shop.example/name" => "http://inside.example/admin",
        "http://shop.example/both" => "http://both.example/admin",
        "http://shop.example/number" => "http://169.254.169.254/latest",
        "http://shop.example/file" => "file:///etc/hosts"
      })

      for path <- ["name", "both", "number"] do
        assert {:refused, sentence} = get("http://shop.example/" <> path)
        assert sentence =~ "inside this network"
      end

      assert {:refused, sentence} = get("http://shop.example/file")
      assert sentence =~ "http://"

      for _asked <- 1..4, do: assert_received({:asked, "GET", "http://shop.example/" <> _path, _})
      refute_received {:asked, _method, _address, _headers}
    end

    test "to the same server keeps the sign-in, and to any other loses it for good" do
      moves!(%{
        "https://shop.example/a" => "/b",
        "https://shop.example/b" => "https://www.shop.example/c",
        "https://www.shop.example/c" => "https://shop.example/d"
      })

      assert {:ok, %{body: "here"}} =
               get("https://shop.example/a", %{
                 headers: %{"x-tenant" => "7", "Accept" => "text/html"},
                 attach: &Req.merge(&1, auth: {:bearer, "t0ken"})
               })

      for path <- ["a", "b"] do
        address = "https://shop.example/" <> path
        assert_received {:asked, "GET", ^address, headers}
        assert %{"authorization" => "Bearer t0ken", "x-tenant" => "7"} = headers
      end

      for address <- ["https://www.shop.example/c", "https://shop.example/d"] do
        assert_received {:asked, "GET", ^address, headers}
        assert headers["accept"] == "text/html"
        refute Map.has_key?(headers, "authorization")
        refute Map.has_key?(headers, "x-tenant")
      end
    end

    test "from https to http on the same host loses the sign-in" do
      moves!(%{"https://shop.example/a" => "http://shop.example/b"})
      attach = &Req.merge(&1, auth: {:bearer, "t0ken"})
      assert {:ok, _here} = get("https://shop.example/a", %{attach: attach})
      assert_received {:asked, "GET", "http://shop.example/b", headers}
      refute Map.has_key?(headers, "authorization")
    end

    test "is the answer of a request that sends something, and of a step that asks for it" do
      moves!(%{"http://shop.example/a" => "/b"}, 308)

      assert {:ok, %{status: 308}} = get("http://shop.example/a", %{method: "POST", body: "x"})
      assert {:ok, %{status: 308}} = get("http://shop.example/a", %{follow: Net.follow?([308])})
      refute_received {:asked, _method, "http://shop.example/b", _headers}
    end

    test "is one request in the telemetry, named by its first host" do
      ref = watch_telemetry([[:mishka_cms, :automation_request, :stop]])
      moves!(%{"http://shop.example/a" => "https://www.shop.example/c"})
      assert {:ok, _here} = get("http://shop.example/a")

      event = [:mishka_cms, :automation_request, :stop]
      assert_received {^event, ^ref, _measured, %{host: "shop.example", status: 200}}
      refute_received {^event, ^ref, _measured, _metadata}
    end
  end
end
