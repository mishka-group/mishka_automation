# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CallPartsTest do
  @moduledoc """
  The parts of the model call (#256) one at a time: what a provider's failure means
  (`MishkaAutomation.AI.Said`), which addresses a call may reach (`MishkaAutomation.AI.Auth`; the
  key kept out of the log is `MishkaAutomation.AI.AuthLogTest`), a request that cannot be sent,
  the session id, and the provider's minute limits (`MishkaAutomation.AI.Limits`).
  """
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.AI.{Auth, Call, Limits, Said}
  alias ReqLLM.Error.API

  defp failed(status, body, headers \\ %{}),
    do:
      API.Request.exception(
        reason: "failed",
        status: status,
        response_body: body,
        headers: headers
      )

  describe "what the provider said" do
    test "a slow down snoozes for the provider's retry-after, capped at an hour" do
      assert {:snooze, 12} = Said.heard(failed(429, %{}, %{"retry-after" => ["12"]}), [])
      assert {:snooze, 3600} = Said.heard(failed(529, %{}, %{"retry-after" => ["99999"]}), [])
      assert {:snooze, 30} = Said.heard(failed(503, %{}), [])
      assert {:snooze, 5} = Said.heard(failed(429, %{}), slow_down: 5)
    end

    test "a refused key is its own answer" do
      assert {:key_refused, "The provider refused the key."} = Said.heard(failed(401, %{}), [])
      assert {:key_refused, _sentence} = Said.heard(failed(403, %{}), [])
    end

    test "any other failure is the provider's status and message, without the key" do
      body = ~s({"error":{"message":"Key sk-test-said is not valid for this model."}})

      assert {:error, sentence} = Said.heard(failed(400, body), secret: "sk-test-said")

      assert unmarked(sentence) ==
               "The provider answered 400: Key [key] is not valid for this model."
    end

    test "a timeout names the seconds, and a sentence is at most 400 characters" do
      assert {:error, late} = Said.heard(API.Timeout.exception([]), timeout: 20_000)
      assert unmarked(late) == "The provider did not answer within 20 seconds."

      assert {:error, sentence} =
               Said.heard(failed(500, %{"message" => String.duplicate("a", 900)}), [])

      assert String.length(sentence) == 400
    end

    test "a failure before the timeout says what it was, how long it took and how often it was sent" do
      said = fn error, opts ->
        assert {:error, sentence} = Said.heard(error, [timeout: 120_000] ++ opts)
        assert Said.passing?(error)
        unmarked(sentence)
      end

      streamed = fn cause -> API.Stream.exception(reason: "Stream failed: …", cause: cause) end
      connecting = %Finch.TransportError{reason: :timeout, phase: :connect}
      late = %Mint.TransportError{reason: :timeout}
      closed = %Mint.TransportError{reason: :closed}

      assert said.(streamed.(connecting), waited: 5_012, tries: 3) ==
               "The connection to the provider timed out after 5 seconds. It was sent 3 times."

      assert said.(%Req.TransportError{reason: :timeout}, waited: 1_040) ==
               "The connection to the provider timed out after 1 second."

      assert said.(API.Timeout.exception(kind: :connect, timeout: 5_000), []) ==
               "The connection to the provider timed out after 5 seconds."

      assert said.(streamed.(closed), waited: 18_200) ==
               "The connection to the provider was closed after 18 seconds, before its answer was complete."

      assert said.(closed, waited: 3) ==
               "The connection to the provider was closed before its answer was complete."

      assert said.(late, waited: 120_004) ==
               "The provider did not answer within 120 seconds."

      assert said.(API.Timeout.exception(kind: :total, timeout: 60_000), waited: 60_002) ==
               "The provider did not answer within 60 seconds."

      assert said.(streamed.(late), waited: 150_000, started?: true) ==
               "The provider stopped in the middle of its answer: nothing more came for 120 seconds."
    end

    test "a stream's failure is the provider's answer inside it, never the struct" do
      streamed = fn cause -> API.Stream.exception(reason: "Stream failed: …", cause: cause) end
      html = "<html><body><h1>400 Bad Request</h1></body></html>"

      assert {:error, sentence} =
               Said.heard(streamed.(failed(400, ~s({"error":{"message":"Bad input."}}))), [])

      assert unmarked(sentence) == "The provider answered 400: Bad input."

      assert {:error, sentence} = Said.heard(streamed.(failed(400, html)), [])
      assert unmarked(sentence) == "The provider answered 400: failed"
      refute sentence =~ "ReqLLM"

      assert {:snooze, 9} = Said.heard(streamed.(failed(429, %{}, %{"retry-after" => ["9"]})), [])
      assert {:key_refused, _sentence} = Said.heard(streamed.(failed(401, %{})), [])

      assert {:error, late} = Said.heard(streamed.(:timeout), timeout: 15_000)
      assert unmarked(late) == "The provider did not answer within 15 seconds."
    end

    test "the key is cut out as it is and URL-encoded" do
      secret = "sk-test/said+key="
      encoded = URI.encode_www_form(secret)
      assert encoded == "sk-test%2Fsaid%2Bkey%3D"

      body =
        JSON.encode!(%{"error" => %{"message" => "Key #{secret} (#{encoded}) is not valid."}})

      assert {:error, sentence} = Said.heard(failed(400, body), secret: secret)
      assert unmarked(sentence) == "The provider answered 400: Key [key] ([key]) is not valid."

      assert Said.without("?key=#{URI.encode(secret, &URI.char_unreserved?/1)}", secret) ==
               "?key=[key]"

      assert Said.cut("no key here", nil) == "no key here"
    end

    test "the message of each shape a provider answers" do
      assert Said.said(%{"error" => %{"message" => "a"}}) == "a"
      assert Said.said(%{"error" => "b"}) == "b"
      assert Said.said([%{"message" => "c"}]) == "c"
      assert Said.said(~s({"message":"d"})) == "d"
      assert Said.said("not json") == nil
    end
  end

  describe "the addresses a call may reach" do
    test "a public address is the call's base, none is ReqLLM's own" do
      assert {:ok, [base_url: "https://93.184.215.10/v1", address: {93, 184, 215, 10}]} =
               Auth.address("https://93.184.215.10/v1")

      assert {:ok, []} = Auth.address(nil)
    end

    test "an address inside the network is refused, unless the host names it" do
      assert {:error, sentence} = Auth.address("http://10.0.0.5:8080")
      assert sentence =~ "inside this network"
      assert {:error, _sentence} = Auth.address("http://169.254.169.254/latest")

      # config/test.exs names localhost, as a host names its own Ollama.
      assert "localhost" in Auth.private_hosts()
      assert {:ok, [base_url: "http://localhost:11434"]} = Auth.address("http://localhost:11434")
    end
  end

  describe "a request" do
    test "without a job or a model, or without a message, is refused before any read" do
      site_id = Ecto.UUID.generate()

      assert {:error, "This call cannot be made: Name a job or a model."} =
               Call.text(%{site_id: site_id, messages: [%{role: "user", content: "Hi"}]})

      assert {:error, "This call cannot be made: Give the model a message."} =
               Call.text(%{site_id: site_id, job: "default"})

      assert {:error, "A stream needs its on_chunk function of one piece."} =
               Call.stream(
                 %{site_id: site_id, job: "default", messages: [%{role: "user", content: "Hi"}]},
                 []
               )

      assert {:error, "A stream needs its on_chunk function of one piece."} =
               Call.stream(
                 %{site_id: site_id, job: "default", messages: [%{role: "user", content: "Hi"}]},
                 on_chunk: fn -> :none end
               )

      assert {:error, "Typed output needs its schema."} =
               Call.object(%{
                 site_id: site_id,
                 job: "default",
                 messages: [%{role: "user", content: "Hi"}]
               })
    end

    test "one session id for a step, another for another step or conversation" do
      run_id = Ecto.UUID.generate()
      site_id = Ecto.UUID.generate()

      assert Call.session(%{run_id: run_id, step_id: "draft"}) == run_id <> ":draft"

      chat = Call.session(%{site_id: site_id, conversation: "c-1"})
      assert chat == Call.session(%{site_id: site_id, conversation: "c-1"})
      refute chat == Call.session(%{site_id: site_id, conversation: "c-2"})
      refute chat == Call.session(%{site_id: Ecto.UUID.generate(), conversation: "c-1"})
      refute Call.session(%{site_id: site_id}) == Call.session(%{site_id: site_id})
    end
  end

  describe "the minute limits" do
    test "requests a minute, per site and provider" do
      provider = %{id: Ecto.UUID.generate(), limits: %{"rpm" => 2}}
      site_a = Ecto.UUID.generate()
      site_b = Ecto.UUID.generate()

      assert :ok = Limits.take(site_a, provider)
      assert :ok = Limits.take(site_a, provider)
      assert {:snooze, seconds} = Limits.take(site_a, provider)
      assert seconds in 1..60
      assert :ok = Limits.take(site_b, provider)
    end

    test "each of two nodes takes its half, so together they stay under the limits" do
      provider = %{id: Ecto.UUID.generate(), limits: %{"rpm" => 10, "tpm" => 100}}

      # Each node counts alone, so two sites' counts stand in for two nodes'.
      for node <- [Ecto.UUID.generate(), Ecto.UUID.generate()] do
        answers = for _call <- 1..6, do: Limits.take(node, provider, 2)
        assert Enum.count(answers, &(&1 == :ok)) == 5
        assert {:snooze, _seconds} = List.last(answers)
      end

      other = %{provider | id: Ecto.UUID.generate()}
      site_id = Ecto.UUID.generate()
      assert :ok = Limits.take(site_id, other, 2)
      assert :ok = Limits.spent(site_id, other, 50)
      assert {:snooze, _seconds} = Limits.take(site_id, other, 2)
    end

    test "a minute's first call drops the minutes before it, and only the first looks for them" do
      provider = %{id: Ecto.UUID.generate(), limits: %{"rpm" => 10}}
      site_id = Ecto.UUID.generate()
      minute = div(System.system_time(:second), 60)
      old = {site_id, provider.id, :tokens, minute - 5}

      assert :ok = Limits.take(site_id, provider)
      :ets.insert(Limits, {old, 7})

      # Both the minute that goes on and the next one had a call, should the clock turn now.
      for now <- [minute, minute + 1],
          do: :ets.insert(Limits, {{site_id, provider.id, :requests, now}, 1})

      assert :ok = Limits.take(site_id, provider)
      assert :ets.member(Limits, old)

      for now <- [minute, minute + 1],
          do: :ets.delete(Limits, {site_id, provider.id, :requests, now})

      assert :ok = Limits.take(site_id, provider)
      refute :ets.member(Limits, old)
    end

    test "tokens a minute: a call after the minute's tokens are spent snoozes" do
      provider = %{id: Ecto.UUID.generate(), limits: %{"tpm" => 100}}
      site_id = Ecto.UUID.generate()

      assert :ok = Limits.take(site_id, provider)
      assert :ok = Limits.spent(site_id, provider, 100)
      assert {:snooze, _seconds} = Limits.take(site_id, provider)
    end
  end
end
