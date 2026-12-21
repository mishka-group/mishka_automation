# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CallPartsTest do
  @moduledoc """
  The parts of the model call (#256) one at a time: what a provider's failure means
  (`MishkaAutomation.AI.Said`), which addresses a call may reach (`MishkaAutomation.AI.Auth`),
  a request that cannot be sent, the session id, and the provider's minute limits
  (`MishkaAutomation.AI.Limits`).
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
      assert {:ok, [base_url: "https://203.0.113.10/v1"]} =
               Auth.address("https://203.0.113.10/v1")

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

    test "tokens a minute: a call after the minute's tokens are spent snoozes" do
      provider = %{id: Ecto.UUID.generate(), limits: %{"tpm" => 100}}
      site_id = Ecto.UUID.generate()

      assert :ok = Limits.take(site_id, provider)
      assert :ok = Limits.spent(site_id, provider, 100)
      assert {:snooze, _seconds} = Limits.take(site_id, provider)
    end
  end
end
