# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypesTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepTypes

  alias MishkaAutomation.StepTypes.{
    Approval,
    Condition,
    Core,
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
    {:ok, built} = StepType.info(module).settings.builder(attrs)
    built
  end

  defp exec(module, settings, context \\ %{}),
    do:
      Jido.Exec.run(module, %{settings: settings, input: Map.get(context, :input, %{})}, context)

  describe "the registry" do
    test "lists the core step types once each, with their info" do
      keys = Enum.map(StepTypes.infos(), & &1.key)

      for key <- ~w(http health_check delay condition approval question),
          do: assert(key in keys)

      assert length(keys) == length(Enum.uniq(keys))
      assert {:ok, Http} = StepTypes.fetch("http")
      assert :error = StepTypes.fetch("nope")
      assert :error = StepTypes.fetch(nil)
    end

    test "every core step type is a Jido Action with a translated label and summary" do
      for module <- Core.types() do
        info = StepType.info(module)
        assert is_binary(info.label) and info.label != ""
        assert is_binary(info.summary) and info.summary != ""
        assert info.kind in MishkaAutomationWeb.Design.step_kinds()
        assert module.name() =~ "automation_"
      end
    end

    test "refuses a bad declaration at compile time" do
      good = [key: "ext.ping", kind: :tool, effect: :outside, outcomes: ["ok"]]
      assert %{key: "ext.ping", settings: nil} = StepType.check_options!(good)

      assert_raise ArgumentError, ~r/key/, fn ->
        StepType.check_options!(Keyword.put(good, :key, "Bad Key"))
      end

      assert_raise ArgumentError, ~r/kind/, fn ->
        StepType.check_options!(Keyword.put(good, :kind, :robot))
      end

      assert_raise ArgumentError, ~r/effect/, fn ->
        StepType.check_options!(Keyword.put(good, :effect, :all))
      end

      assert_raise ArgumentError, ~r/outcomes/, fn ->
        StepType.check_options!(Keyword.put(good, :outcomes, ["error"]))
      end
    end

    test "names the outcomes that mean it did not go well, always among its outcomes" do
      good = [key: "ext.ask", kind: :human, effect: :none, outcomes: ["yes", "no"]]

      assert %{failures: []} = StepType.check_options!(good)
      assert %{failures: ["no"]} = StepType.check_options!(Keyword.put(good, :failures, ["no"]))

      assert_raise ArgumentError, ~r/failures/, fn ->
        StepType.check_options!(Keyword.put(good, :failures, ["maybe"]))
      end

      assert_raise ArgumentError, ~r/failures/, fn ->
        StepType.check_options!(Keyword.put(good, :failures, "no"))
      end

      assert StepType.failures(%{failures: ["no"]}) == ["error", "no"]
      assert StepType.failures(%{}) == ["error"]

      for module <- Core.types() do
        assert "error" in StepType.failures(StepType.info(module))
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

    test "each request is a telemetry span with its host and outcome, never its path" do
      ref =
        :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_request, :stop]])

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
