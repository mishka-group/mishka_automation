# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.PlatformTest do
  @moduledoc """
  A chat platform against its contract (ADR 0056): only its own request is believed, what it hears
  is in the shared words, and what it writes fits. With the ways a platform proves itself.
  """

  use MishkaAutomation.Test.PlatformCase,
    async: true,
    module: MishkaAutomation.Test.ChatPlatform

  alias MishkaAutomation.Channels.Proof
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Test.ChatPlatform

  @at ~U[2026-12-23 09:00:00Z]
  @message JSON.encode!(%{id: "7", room: "r1", who: "41", text: "When do you open?"})
  @press JSON.encode!(%{id: "8", room: "r1", who: "41", button: "c:1:yes", on: "m1"})

  setup do
    %{account: account("probe.chat", secrets: %{signing: "right"})}
  end

  defp sent(body, at \\ @at), do: request(body, ChatPlatform.signed(body, "right", at), @at)

  test "only the platform's own request is believed, and only while it is new", ctx do
    assert_proven(ChatPlatform, sent(@message), ctx.account)

    old = sent(@message, DateTime.add(@at, -301))
    assert ChatPlatform.verify(old, ctx.account) == {:error, :old}
  end

  test "a message and a press are heard in the shared words, and typing is nothing", ctx do
    assert [%{kind: :direct, text: "When do you open?", event_id: "7", from: from}] =
             assert_heard(ChatPlatform, sent(@message), ctx.account)

    assert %{external_id: "41", user_id: nil, bot?: false} = from

    assert [%{kind: :press, press: %{action: "c:1:yes", message_id: "m1"}}] =
             assert_heard(ChatPlatform, sent(@press), ctx.account)

    assert_nothing_heard(ChatPlatform, sent(~s({"typing": "41"})), ctx.account)
  end

  test "a text over the limit is written in parts, all of it", ctx do
    text = "We open at nine on weekdays and at ten on Saturdays."
    payloads = assert_rendered(ChatPlatform, %{text: text}, ctx.account)
    assert Enum.map_join(payloads, & &1["text"]) == text
  end

  test "neither a secret nor what a person wrote is in a log line", ctx do
    line = inspect({ctx.account, sent(@message)})
    refute line =~ "right"
    refute line =~ "When do you open?"
    refute line =~ "x-probe-signature"
  end

  describe "the ways to prove a request" do
    test "a secret in a header" do
      assert Proof.secret("s3", "s3") == :ok
      assert Proof.secret("s3", "s4") == {:error, :wrong}
      for none <- [nil, ""], do: assert(Proof.secret(none, "s3") == {:error, :unsigned})
      for none <- [nil, ""], do: assert(Proof.secret("s3", none) == {:error, :wrong})
      assert Proof.secret("", "") == {:error, :unsigned}
    end

    test "an HMAC over what was signed, in either case of its hex" do
      proof = :hmac |> :crypto.mac(:sha256, "key", "a:b") |> Base.encode16()

      assert Proof.hmac(proof, "key", ["a", ":", "b"]) == :ok
      assert Proof.hmac(String.downcase(proof), "key", "a:b") == :ok
      assert Proof.hmac(proof, "key", "a:c") == {:error, :wrong}
      assert Proof.hmac(proof, "", "a:b") == {:error, :wrong}
      assert Proof.hmac(nil, "key", "a:b") == {:error, :unsigned}
    end

    test "an Ed25519 signature, and nothing that cannot be read as one" do
      {public, private} = :crypto.generate_key(:eddsa, :ed25519)
      proof = :eddsa |> :crypto.sign(:none, "1:body", [private, :ed25519]) |> Base.encode16()
      key = Base.encode16(public, case: :lower)

      assert Proof.ed25519(proof, key, ["1:", "body"]) == :ok
      assert Proof.ed25519(proof, key, "2:body") == {:error, :wrong}
      assert Proof.ed25519(proof, nil, "1:body") == {:error, :wrong}
      assert Proof.ed25519("zz", key, "1:body") == {:error, :wrong}
      assert Proof.ed25519(nil, key, "1:body") == {:error, :unsigned}
    end

    test "a time that is near, before or after" do
      now = DateTime.to_unix(@at)

      for apart <- [-300, 0, 300], do: assert(Proof.fresh("#{now + apart}", @at) == :ok)
      for apart <- [-301, 301], do: assert(Proof.fresh("#{now + apart}", @at) == {:error, :old})
      for none <- [nil, "", "soon"], do: assert(Proof.fresh(none, @at) == {:error, :unsigned})
    end
  end

  test "every kind a platform may say it hears is one the shared shape has" do
    for kind <- MishkaAutomation.Channels.Heard.kinds() do
      name = Module.concat(__MODULE__, "Hears#{kind}")

      [{module, _code} | _rest] =
        Code.compile_string("""
        defmodule #{inspect(name)} do
          use MishkaAutomation.Channels.Platform,
            key: "probe.k", label: "K", summary: "K.", listens: [:poll],
            hears: [#{inspect(kind)}], text_limit: 1
          def verify(_request, _account), do: :ok
          def heard(_request, _account), do: {:ok, []}
          def guide(_account), do: {:error, "No."}
          def check(_account), do: {:error, "No."}
          def setup(_account), do: {:error, "No."}
          def render(_message, _account), do: []
          def send(_payload, _room, _account), do: {:refused, "No."}
          def link_hint(_code, _account), do: %{text: "", url: nil}
        end
        """)

      assert Plugins.values(module).hears == [kind]
    end
  end
end
