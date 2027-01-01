# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypesTest do
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Case, only: [watch_telemetry: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{Plugins, StepType}

  alias MishkaAutomation.StepType.{
    Approval,
    Condition,
    Delay,
    HealthCheck,
    Http,
    Human,
    Join,
    Net,
    Question
  }

  # A public address written as an IP, so the check needs no DNS; Req.Test answers for it.
  @public "http://93.184.215.14"

  defp settings(module, attrs) do
    {:ok, built} = module.info().settings.builder(attrs)
    built
  end

  defp exec(module, settings, context \\ %{}),
    do:
      Jido.Exec.run(module, %{settings: settings, input: Map.get(context, :input, %{})}, context)

  describe "the registry" do
    test "lists the core step types once each, with their info" do
      keys = Enum.map(Plugins.infos(:step_types), & &1.key)

      for key <- ~w(http health_check delay condition approval question),
          do: assert(key in keys)

      assert length(keys) == length(Enum.uniq(keys))
      assert {:ok, Http} = Plugins.fetch(:step_types, "http")
      assert :error = Plugins.fetch(:step_types, "nope")
      assert :error = Plugins.fetch(:step_types, nil)
    end

    test "every core step type is a Jido Action with a translated label and summary" do
      for module <- Plugins.core(:step_types) do
        info = module.info()
        assert is_binary(info.label) and info.label != ""
        assert is_binary(info.summary) and info.summary != ""
        assert info.kind in MishkaAutomationWeb.Design.step_kinds()
        assert module.name() =~ "automation_"
      end
    end

    test "refuses a bad declaration at compile time" do
      good = %{
        key: "ext.ping",
        label: "Ping",
        summary: "Pings.",
        kind: :tool,
        effect: :outside,
        repeat: :keyed,
        outcomes: ["ok"]
      }

      assert {:ok, %StepType{key: "ext.ping", settings: nil}} = StepType.builder(good)

      for {field, bad} <- [key: "Bad Key", kind: :robot, effect: :all, outcomes: ["error"]],
          do: assert({:error, _errors} = StepType.builder(Map.put(good, field, bad)), "#{field}")
    end

    test "a step type may say what a repeat of it does, among four words, or nothing" do
      good = %{
        key: "ext.note",
        label: "Note",
        summary: "Notes.",
        kind: :auto,
        effect: :none,
        outcomes: ["ok"]
      }

      assert {:ok, %{repeat: nil}} = StepType.builder(good)

      for repeat <- [:harmless, :ours, :keyed, :unsafe],
          do: assert({:ok, %{repeat: ^repeat}} = StepType.builder(Map.put(good, :repeat, repeat)))

      assert {:error, _errors} = StepType.builder(Map.put(good, :repeat, :twice))
    end

    test "a step type with an effect must say what a repeat of it does" do
      ping = %{
        key: "ext.ping",
        label: "Ping",
        summary: "Pings.",
        kind: :tool,
        effect: :outside,
        outcomes: ["ok"]
      }

      assert {:error, errors} = StepType.builder(ping)
      assert inspect(errors) =~ "repeat"
      assert {:ok, _type} = StepType.builder(Map.put(ping, :effect, :none))

      for module <- Plugins.all(:step_types),
          Plugins.values(module).effect != :none,
          do: assert(Plugins.values(module).repeat, inspect(module))

      assert_raise CompileError, ~r/repeat/, fn ->
        Code.compile_string("""
        defmodule MishkaAutomation.StepTypesTest.NoRepeat do
          use MishkaAutomation.StepType,
            key: "ext.no_repeat",
            label: "No repeat",
            summary: "Acts.",
            kind: :tool,
            effect: :outside,
            outcomes: ["ok"]
        end
        """)
      end
    end

    test "the guide on repeats is a page of the docs, and every extra page exists" do
      extras = Mix.Project.config()[:docs][:extras]

      names =
        Enum.map(extras, fn
          {name, _opts} -> to_string(name)
          name -> name
        end)

      assert "docs/when-a-step-runs-twice.md" in names
      assert StepType.repeat_guide() =~ "when-a-step-runs-twice.html"

      for name <- names, String.ends_with?(name, ".md"), do: assert(File.exists?(name), name)
    end

    test "a step's repeat comes from its type, or from its settings when the type reads them" do
      assert StepType.repeat(%{"type" => "flow.log", "settings" => %{}}) == :harmless
      assert StepType.repeat(%{"type" => "cms.notify"}) == :ours
      assert StepType.repeat(%{"type" => "signal"}) == :ours
      assert StepType.repeat(%{"type" => "http", "settings" => %{"method" => "POST"}}) == :keyed
      assert StepType.repeat(%{"type" => "http", "settings" => %{"method" => "get"}}) == :harmless
      assert StepType.repeat(%{"type" => "http", "settings" => %{}}) == :harmless
      assert StepType.repeat(%{"type" => "cms.send_email"}) == :ours
      assert StepType.repeat(%{"type" => "cms.tool_call"}) == :unsafe
      assert StepType.repeat(%{"type" => "gone"}) == :unsafe
    end

    test "the core step types that run in memory are the ones that ask nobody and write no row" do
      memory =
        for module <- Plugins.core(:step_types),
            Plugins.values(module).memory,
            do: Plugins.key(module)

      assert Enum.sort(memory) ==
               Enum.sort(~w(flow.log flow.answer condition script.lua delay health_check http))

      assert StepType.memory(%{"type" => "http", "settings" => %{"method" => "POST"}})

      assert StepType.memory(%{"type" => "http", "settings" => %{"connection" => "Shop"}})

      assert {false, _why} =
               StepType.memory(%{"type" => "delay", "settings" => %{"mode" => "until"}})

      assert StepType.memory(%{"type" => "delay", "settings" => %{"seconds" => 2}})
      assert {false, _why} = StepType.memory(%{"type" => "approval"})
      assert {false, _why} = StepType.memory(%{"type" => "cms.notify"})
      assert {false, _why} = StepType.memory(%{"type" => "gone"})
    end

    test "every core step type that only reads is harmless to repeat" do
      harmless =
        for module <- Plugins.core(:step_types),
            StepType.harmless?(module),
            do: Plugins.key(module)

      assert Enum.sort(harmless) ==
               Enum.sort(
                 ~w(flow.log flow.answer condition script.lua delay health_check caught recover
                            approval question join fan_out for_each data.transform
                            github.issue github.open_work github.pull_news
                            github.flaky_tests github.new_issue github.held_issues)
               )

      for module <- Plugins.core(:step_types),
          StepType.harmless?(module),
          values = Plugins.values(module),
          values.reads_when != %{},
          do: assert(values.effect == :none)

      refute StepType.harmless?(nil)
    end

    test "names the outcomes that mean it did not go well, always among its outcomes" do
      good = %{
        key: "ext.ask",
        label: "Ask",
        summary: "Asks.",
        kind: :human,
        effect: :none,
        outcomes: ["yes", "no"]
      }

      assert {:ok, %{failures: []}} = StepType.builder(good)
      assert {:ok, %{failures: ["no"]}} = StepType.builder(Map.put(good, :failures, ["no"]))
      assert {:error, _errors} = StepType.builder(Map.put(good, :failures, ["maybe"]))
      assert {:error, _errors} = StepType.builder(Map.put(good, :failures, "no"))

      assert StepType.failures(%{failures: ["no"]}) == ["error", "no"]
      assert StepType.failures(%{}) == ["error"]

      for module <- Plugins.core(:step_types) do
        assert "error" in StepType.failures(module.info())
      end
    end
  end

  describe "the address check" do
    test "refuses addresses inside the network and other schemes" do
      for url <-
            ~w(http://127.0.0.1 http://10.1.2.3/x http://192.168.0.1 http://169.254.169.254 http://[::1]/) do
        assert {:error, _} = Net.check_address(url), url
      end

      assert {:error, _} = Net.check_address("ftp://93.184.215.14")
      assert :ok = Net.check_address(@public)
    end

    test "reads mapped IPv6 addresses as their IPv4 address" do
      assert Net.private?({0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1})
      refute Net.private?({8, 8, 8, 8})
    end
  end

  describe "http" do
    test "settings refuse a bad address, method and headers" do
      assert {:error, _} = Http.Settings.builder(%{"url" => "javascript:alert(1)"})
      assert {:error, _} = Http.Settings.builder(%{"url" => @public, "method" => "TRACE"})

      assert {:error, _} =
               Http.Settings.builder(%{"url" => @public, "headers" => %{"x" => "a\r\nb"}})

      assert %Http.Settings{method: "POST"} =
               settings(Http, %{"url" => @public, "method" => "post"})
    end

    test "a header named like an atom the app knows stays a string, and is accepted twice" do
      known = [:accept, :host, :method]
      headers = Map.new(known, &{Atom.to_string(&1), "text/plain"})

      assert {:ok, %Http.Settings{headers: first}} =
               Http.Settings.builder(%{"url" => @public, "headers" => headers})

      assert first == headers

      stored = MishkaAutomation.Shapes.to_data(%{"url" => @public, "headers" => first})

      assert {:ok, %Http.Settings{headers: ^headers}} = Http.Settings.builder(stored)

      [value] =
        for %{"value" => value} <-
              MishkaAutomation.Builder.Typed.ops(
                MishkaAutomation.Builder.StepSetup,
                "fetch",
                %{"settings" => %{"url" => @public, "headers" => Jason.encode!(headers)}},
                %{settings_module: Http.Settings}
              ),
            do: value

      assert value["headers"] == headers
      assert {:ok, %Http.Settings{headers: ^headers}} = Http.Settings.builder(value)
    end

    test "passes the answer on and sends the step's key on a write" do
      Req.Test.stub(Net, fn conn ->
        assert Plug.Conn.get_req_header(conn, "idempotency-key") == ["run-1:step-a:1"]
        Req.Test.json(conn, %{"id" => 7})
      end)

      http = settings(Http, %{"url" => @public <> "/posts", "method" => "POST", "body" => "{}"})

      assert {:ok, %{outcome: "ok", output: %{"status" => 200, "body" => %{"id" => 7}}}} =
               exec(Http, http, %{key: "run-1:step-a:1"})
    end

    test "fails on a status it does not expect" do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 500, "down"))
      assert {:error, _} = exec(Http, settings(Http, %{"url" => @public}))
    end

    test "never reaches an address inside the network" do
      assert {:error, _} = exec(Http, settings(Http, %{"url" => "http://127.0.0.1:4000/admin"}))
    end

    test "fills the address, the body and each header's value from the run" do
      test = self()

      Req.Test.stub(Net, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:sent, conn.request_path, Plug.Conn.get_req_header(conn, "x-order"), body})
        Req.Test.json(conn, %{})
      end)

      http =
        settings(Http, %{
          "url" => @public <> "/orders/{{input.id}}",
          "method" => "POST",
          "headers" => %{"x-order" => "order {{input.id}}"},
          "body" => ~s({"id": {{input.id}}, "note": "{{input.note}}"})
        })

      input = %{"input" => %{"id" => 7, "note" => ~s(a "quoted"\nnote)}}
      assert {:ok, %{outcome: "ok"}} = exec(Http, http, %{input: input})

      assert_received {:sent, "/orders/7", ["order 7"], body}
      assert JSON.decode!(body) == %{"id" => 7, "note" => ~s(a "quoted"\nnote)}
    end

    test "an address with placeholders saves when its scheme and host stand without them" do
      assert {:ok, %Http.Settings{url: "https://{{input.host}}/x/{{ input.id }}"}} =
               Http.Settings.builder(%{"url" => "https://{{input.host}}/x/{{ input.id }}"})

      assert {:error, _} = Http.Settings.builder(%{"url" => "{{input.scheme}}://example.com"})
      assert {:error, _} = Http.Settings.builder(%{"url" => "{{input.scheme}}{{input.rest}}"})
    end

    test "an address that is one placeholder saves, but never with a connection" do
      assert {:ok, %Http.Settings{url: "{{input.url}}"}} =
               Http.Settings.builder(%{"url" => " {{input.url}} "})

      assert {:error, _} =
               Http.Settings.builder(%{"url" => "{{input.url}}", "connection" => "The service"})
    end

    test "an address a person gives when they start the run is checked before it is asked" do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, {:reached, conn.host})
        Plug.Conn.send_resp(conn, 200, "ok")
      end)

      http = settings(Http, %{"url" => "{{input.url}}"})
      ask = fn url -> exec(Http, http, %{input: %{"input" => %{"url" => url}}}) end

      for url <- [
            "http://127.0.0.1:4030/admin",
            "http://localhost:4030/",
            "http://0.0.0.0/",
            "http://10.0.0.5/",
            "http://172.16.0.1/",
            "http://192.168.1.1/",
            "http://100.64.0.1/",
            "http://169.254.169.254/latest/meta-data/",
            "http://[::1]/",
            "http://[fd00::1]/",
            "http://[fe80::1]/",
            "http://[::ffff:127.0.0.1]/",
            "http://[64:ff9b::a9fe:a9fe]/",
            "http://[2002:7f00:1::]/",
            "http://2130706433/",
            "http://0x7f.1/"
          ] do
        assert {:error, error} = ask.(url), url
        assert Exception.message(error) =~ "inside this network", url
      end

      for url <- ["file:///etc/passwd", "ftp://93.184.215.14/", "93.184.215.14", "", "/admin"] do
        assert {:error, error} = ask.(url), url
        assert Exception.message(error) =~ "must start with http", url
      end

      refute_received {:reached, _host}
      assert {:ok, %{output: %{"body" => "ok"}}} = ask.(" #{@public}/news \n")
      assert_received {:reached, "93.184.215.14"}
    end

    test "a page that moved is read where it went, and an address inside the network never is" do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, {:reached, conn.host})

        conn
        |> Plug.Conn.put_resp_header("location", "http://169.254.169.254/latest/")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert {:error, error} =
               exec(Http, settings(Http, %{"url" => "{{input.url}}"}), %{
                 input: %{"input" => %{"url" => @public}}
               })

      assert Exception.message(error) =~ "inside this network"
      assert_received {:reached, "93.184.215.14"}
      refute_received {:reached, _inside}

      moved!()
      step = %{"url" => @public <> "/old"}

      assert {:ok, %{output: %{"status" => 200, "body" => "moved"}}} =
               exec(Http, settings(Http, step))

      asks = Map.put(step, "expect_status", [301])
      assert {:ok, %{output: %{"status" => 301}}} = exec(Http, settings(Http, asks))
    end

    # `/old` moved to `/new`.
    defp moved! do
      Req.Test.stub(Net, fn
        %{request_path: "/new"} = conn ->
          Plug.Conn.send_resp(conn, 200, "moved")

        conn ->
          conn |> Plug.Conn.put_resp_header("location", "/new") |> Plug.Conn.send_resp(301, "")
      end)
    end

    test "an answer larger than the site reads fails the step with a sentence" do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 200, String.duplicate("a", 5_000_001)))
      assert {:error, error} = exec(Http, settings(Http, %{"url" => @public}))
      assert error |> Exception.message() |> unmarked() =~ "larger than 5 MB"

      assert {:ok, %{outcome: "unhealthy", output: %{"reason" => reason}}} =
               exec(HealthCheck, settings(HealthCheck, %{"url" => @public}))

      assert unmarked(reason) =~ "larger than 5 MB"
    end

    test "a filled address that points inside the network is refused, and never sent" do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, :reached)
        Req.Test.json(conn, %{})
      end)

      http = settings(Http, %{"url" => "http://{{input.host}}/admin"})

      for host <- ["127.0.0.1", "10.0.0.5", "169.254.169.254"] do
        assert {:error, error} = exec(Http, http, %{input: %{"input" => %{"host" => host}}})
        assert Exception.message(error) =~ "inside this network"
      end

      refute_received :reached
    end

    test "a header's value that is not one line once filled is refused, and never sent" do
      test = self()

      Req.Test.stub(Net, fn conn ->
        send(test, :reached)
        Req.Test.json(conn, %{})
      end)

      http = settings(Http, %{"url" => @public, "headers" => %{"x-note" => "{{input.note}}"}})

      assert {:error, %{details: %{reason: %{retryable: false}}}} =
               exec(Http, http, %{input: %{"input" => %{"note" => "a\r\nx-admin: 1"}}})

      refute_received :reached
    end

    test "the sandbox warns about a write to a receiver nobody marked" do
      post = settings(Http, %{url: @public, method: "POST"})
      assert [warning] = Http.sandbox_warnings(post, %{})
      assert warning =~ "twice"
      assert warning =~ StepType.repeat_guide()
      assert Http.sandbox_warnings(%{post | receiver: "honours"}, %{}) == []
      assert Http.sandbox_warnings(%{post | receiver: "ignores"}, %{}) == []
      assert Http.sandbox_warnings(settings(Http, %{url: @public}), %{}) == []
    end

    test "the sandbox preview writes the request down filled" do
      http =
        settings(Http, %{
          "url" => @public <> "/orders/{{input.id}}",
          "method" => "POST",
          "body" => ~s({"id": {{input.id}}})
        })

      preview = Http.preview(http, %{data: %{"input" => %{"id" => 7}}, key: "k"})

      assert %{"url" => url, "body" => ~s({"id": 7}), "headers" => %{"idempotency-key" => "k"}} =
               preview

      assert url == @public <> "/orders/7"
    end

    test "each request is a telemetry span with its host and outcome, never its path" do
      ref = watch_telemetry([[:mishka_cms, :automation_request, :stop]])

      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 201, ""))

      exec(
        Http,
        settings(Http, %{"url" => "http://93.184.215.15/secret?token=x", "method" => "PUT"})
      )

      assert_received {[:mishka_cms, :automation_request, :stop], ^ref, %{duration: _},
                       %{host: "93.184.215.15", method: "PUT", outcome: :answered, status: 201} =
                         meta}

      refute Enum.any?(Map.values(meta), &(is_binary(&1) and &1 =~ "secret"))
    end
  end

  describe "health_check" do
    test "is healthy on an expected answer that holds the text" do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 200, "all good"))
      check = settings(HealthCheck, %{"url" => @public, "contains" => "good"})

      assert {:ok, %{outcome: "healthy", output: %{"status" => 200, "latency_ms" => _}}} =
               exec(HealthCheck, check)
    end

    test "an address with a value in braces is sent to the field that takes one" do
      assert {:error, refused} = HealthCheck.info().settings.builder(%{"url" => "{{input.page}}"})
      assert inspect(refused) =~ "Address from an earlier step"
    end

    test "a site that moved is as well as the page it moved to, unless the redirect is expected" do
      moved!()
      check = %{"url" => @public <> "/old", "contains" => "moved"}
      assert {:ok, %{outcome: "healthy"}} = exec(HealthCheck, settings(HealthCheck, check))

      asks = %{"url" => @public <> "/old", "expect_status" => [301]}

      assert {:ok, %{outcome: "healthy", output: %{"status" => 301}}} =
               exec(HealthCheck, settings(HealthCheck, asks))
    end

    test "says the address it asked and whether it is well" do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 503, "busy"))
      {:ok, %{output: output}} = exec(HealthCheck, settings(HealthCheck, %{"url" => @public}))
      assert %{"healthy" => false, "url" => @public, "reason" => _why} = output
    end

    test "described, a web page needs a title and a description, and nothing else does" do
      check = settings(HealthCheck, %{"url" => @public, "described" => true})
      title = "<head><title>Mugs</title>"

      for {body, type, reason} <- [
            {title <> ~s(<meta name="description" content="Our mugs"></head>), "text/html", nil},
            {title <> "</head>", "text/html", "The page has no description."},
            {title <> ~s(<meta name="description" content=" "></head>), "text/html",
             "The page has no description."},
            {"<body><svg><title>Icon</title></svg></body>", "text/html",
             "The page has no title."},
            {title <> String.duplicate("<div>", 2_000), "text/html",
             "This page is nested too deeply to be read."},
            {"plain", "text/plain", nil}
          ] do
        Req.Test.stub(Net, fn conn ->
          conn |> Plug.Conn.put_resp_content_type(type) |> Plug.Conn.send_resp(200, body)
        end)

        assert {:ok, %{output: output}} = exec(HealthCheck, check)
        assert {body, output["reason"]} == {body, reason}
      end
    end

    test "is unhealthy on a bad status, missing text or no server" do
      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 503, "busy"))

      assert {:ok, %{outcome: "unhealthy"}} =
               exec(HealthCheck, settings(HealthCheck, %{"url" => @public}))

      Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 200, "hello"))

      assert {:ok, %{outcome: "unhealthy", output: %{"reason" => reason}}} =
               exec(HealthCheck, settings(HealthCheck, %{"url" => @public, "contains" => "good"}))

      assert reason =~ "text"

      Req.Test.stub(Net, &Req.Test.transport_error(&1, :econnrefused))

      assert {:ok, %{outcome: "unhealthy"}} =
               exec(HealthCheck, settings(HealthCheck, %{"url" => @public}))
    end
  end

  describe "delay" do
    test "waits the given seconds, then goes on" do
      now = ~U[2026-11-30 10:00:00Z]
      delay = settings(Delay, %{"seconds" => "90"})
      assert {:ok, %{wait: %{until: ~U[2026-11-30 10:01:30Z]}}} = exec(Delay, delay, %{now: now})
      assert {:ok, %{outcome: "ok"}} = exec(Delay, delay, %{resume: %{}})
    end

    test "refuses no time and more than 30 days" do
      assert {:error, _} = Delay.Settings.builder(%{"seconds" => 0})
      assert {:error, _} = Delay.Settings.builder(%{"seconds" => 2_592_001})
      assert {:error, _} = Delay.Settings.builder(%{})
    end

    test "waits for a while unless told to wait until a time, which then needs a clock time" do
      assert {:ok, %{mode: "for", seconds: 5}} = Delay.Settings.builder(%{"seconds" => 5})

      assert {:ok, %{mode: "until", until: "09:30"}} =
               Delay.Settings.builder(%{"mode" => "until", "until" => " 09:30 "})

      assert {:ok, %{until: "2026-12-24 18:00"}} =
               Delay.Settings.builder(%{"mode" => "until", "until" => "2026-12-24 18:00"})

      for bad <- [nil, "", "9:30", "25:00", "09:60", "2026-02-30 10:00", "tomorrow"] do
        assert {:error, _} = Delay.Settings.builder(%{"mode" => "until", "until" => bad}),
               "#{inspect(bad)} is refused"
      end

      assert {:error, _} = Delay.Settings.builder(%{"mode" => "soon", "seconds" => 5})
    end

    test "a clock time is its next one in the site's zone, a date and time that one, in UTC" do
      now = ~U[2026-11-30 10:00:00Z]

      assert Delay.until_at("09:30", "Etc/UTC", now) == ~U[2026-12-01 09:30:00Z]
      assert Delay.until_at("10:00", "Etc/UTC", now) == ~U[2026-12-01 10:00:00Z]
      assert Delay.until_at("10:01", "Etc/UTC", now) == ~U[2026-11-30 10:01:00Z]
      assert Delay.until_at("20:00", "Asia/Tokyo", now) == ~U[2026-11-30 11:00:00Z]
      assert Delay.until_at("18:00", "Asia/Tokyo", now) == ~U[2026-12-01 09:00:00Z]
      assert Delay.until_at("2026-12-24 18:00", "Europe/Berlin", now) == ~U[2026-12-24 17:00:00Z]
      assert Delay.until_at("2026-12-24T18:00", "Nowhere/Else", now) == ~U[2026-12-24 18:00:00Z]
    end

    test "a step until a time waits until it, and goes on at once when it already passed" do
      now = ~U[2026-11-30 10:00:00Z]
      later = settings(Delay, %{"mode" => "until", "until" => "2026-12-01 08:00"})
      passed = settings(Delay, %{"mode" => "until", "until" => "2026-11-29 08:00"})

      assert {:ok, %{wait: %{until: ~U[2026-12-01 08:00:00Z]}}} =
               exec(Delay, later, %{now: now})

      assert {:ok, %{outcome: "ok"}} = exec(Delay, passed, %{now: now})
    end
  end

  describe "condition" do
    setup do
      data = %{
        "input" => %{"title" => "Hello world", "tags" => ["a", "b"], "live" => true},
        "steps" => %{"fetch" => %{"output" => %{"status" => 200, "items" => [%{"sku" => "X1"}]}}}
      }

      %{data: data}
    end

    defp rule(path, op, value \\ nil), do: %{"path" => path, "op" => op, "value" => value}

    defp decide(rules, data, match \\ "all") do
      condition = settings(Condition, %{"match" => match, "rules" => rules})
      {:ok, %{outcome: outcome}} = exec(Condition, condition, %{input: data})
      outcome
    end

    test "compares form text with the value's own type", %{data: data} do
      assert decide([rule("steps.fetch.output.status", "eq", "200")], data) == "true"
      assert decide([rule("steps.fetch.output.status", "gte", "500")], data) == "false"
      assert decide([rule("input.live", "eq", "true")], data) == "true"
    end

    test "reads list items and supports text and list operators", %{data: data} do
      assert decide([rule("steps.fetch.output.items.0.sku", "eq", "X1")], data) == "true"
      assert decide([rule("input.title", "contains", "world")], data) == "true"
      assert decide([rule("input.tags", "contains", "b")], data) == "true"
      assert decide([rule("input.title", "one_of", "Hi, Hello world")], data) == "true"
      assert decide([rule("input.missing", "empty")], data) == "true"
    end

    test "all and any", %{data: data} do
      rules = [rule("input.live", "eq", "true"), rule("input.title", "eq", "nope")]
      assert decide(rules, data, "all") == "false"
      assert decide(rules, data, "any") == "true"
    end

    test "never orders a number against text", %{data: data} do
      assert decide([rule("steps.fetch.output.status", "gt", "abc")], data) == "false"
    end

    test "settings refuse a bad path and operator" do
      assert {:error, _} =
               Condition.Settings.builder(%{"rules" => [rule("Input Title", "eq", "x")]})

      assert {:error, _} =
               Condition.Settings.builder(%{"rules" => [rule("input.x", "like", "x")]})
    end
  end

  describe "approval and question" do
    @ask %{"prompt" => "Publish this?", "answered_by" => ["role:publisher"]}

    test "an approval stops on a decision and follows the answer" do
      approval = settings(Approval, @ask)
      assert :ok = Approval.check_settings(approval)
      now = ~U[2026-11-30 10:00:00Z]

      assert {:ok, %{wait: %{decision: decision}}} = exec(Approval, approval, %{now: now})
      assert decision.kind == "approval"
      assert decision.expires_at == nil

      own = settings(Approval, Map.put(@ask, "timeout_hours", 72))

      assert {:ok, %{wait: %{decision: %{expires_at: ~U[2026-12-03 10:00:00Z]}}}} =
               exec(Approval, own, %{now: now})

      assert {:ok, %{outcome: "approved"}} =
               exec(Approval, approval, %{resume: %{"answer" => "approved"}})

      assert {:ok, %{outcome: "rejected"}} =
               exec(Approval, approval, %{resume: %{"timeout" => true}})

      assert {:error, _} = exec(Approval, approval, %{resume: %{"answer" => "maybe"}})

      assert {:ok, %{outcome: "changes", output: %{"back_to" => "draft", "note" => "Plainer."}}} =
               exec(Approval, approval, %{
                 resume: %{"answer" => "changes", "back_to" => "draft", "note" => "Plainer."}
               })
    end

    test "an approval fails on timeout when set to" do
      approval = settings(Approval, Map.put(@ask, "on_timeout", "fail"))
      assert {:error, _} = exec(Approval, approval, %{resume: %{"timeout" => true}})
    end

    test "who answers must name a user, role or permission" do
      assert {:error, _} = Human.builder(Map.put(@ask, "answered_by", []))
      assert {:error, _} = Human.builder(Map.put(@ask, "answered_by", ["anyone"]))
    end

    test "a question needs a form and checks the answer with it" do
      assert {:error, _} = Question.check_settings(settings(Question, @ask))

      form = %{
        "fields" => [
          %{"name" => "reason", "type" => "string", "label" => "Reason", "required" => true}
        ]
      }

      question = settings(Question, Map.put(@ask, "form", form))
      assert :ok = Question.check_settings(question)
      assert {:error, _} = Approval.check_settings(question)

      assert {:ok, %{wait: %{decision: %{kind: "question", form: %MishkaAutomation.Schema{}}}}} =
               exec(Question, question)

      assert {:ok, %{outcome: "answered", output: %{"reason" => "ok"}}} =
               exec(Question, question, %{resume: %{"answer" => %{"reason" => " ok "}}})

      assert {:error, _} = exec(Question, question, %{resume: %{"answer" => %{}}})

      assert {:ok, %{outcome: "timed_out"}} =
               exec(Question, question, %{resume: %{"timeout" => true}})

      assert {:ok, %{outcome: "rejected", output: %{"note" => "Not now."}}} =
               exec(Question, question, %{resume: %{"answer" => "rejected", "note" => "Not now."}})
    end
  end

  describe "join" do
    test "its rules are the installed join and failure rules, its numbers within their bounds" do
      assert {:ok, _built} =
               Join.Settings.builder(%{"join" => "count", "on_failure" => "continue"})

      assert {:error, _banana} = Join.Settings.builder(%{"join" => "banana"})
      assert {:error, _banana} = Join.Settings.builder(%{"on_failure" => "banana"})
      assert {:error, _zero} = Join.Settings.builder(%{"max_parallel" => 0})
    end
  end

  describe "choose a path" do
    test "is set up once it has a rule" do
      assert {:error, _none} = Condition.Settings.builder(%{"match" => "all", "rules" => []})

      assert {:ok, _one} =
               Condition.Settings.builder(%{
                 "match" => "all",
                 "rules" => [%{"path" => "input.count", "op" => "gte", "value" => "3"}]
               })
    end
  end
end
