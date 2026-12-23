# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.TakesOrders do
  @moduledoc "Takes the command `order` a chat tells, as an extension's hook would."
  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{}

  @impl true
  def call(%{heard: %{kind: :command, command: "order"} = heard, outcome: nil} = data) do
    {:reply, %{data | outcome: %{by: "probe", note: "Order #{heard.text} was read."}}}
  end

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Test.Hooks.TakesEverything do
  @moduledoc "Takes whatever nobody took before it."
  use MishkaInstaller.Event.Hook, event: "automation:channel:heard", initial: %{}

  @impl true
  def call(%{outcome: nil} = data),
    do: {:reply, %{data | outcome: %{by: "last", note: "It was put aside."}}}

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.ChannelsTest do
  @moduledoc """
  The door between a chat and the rest of Automation (ADR 0056): the two shapes, who takes what was
  heard, and what a message is answered while a site has no room.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Channels, Events, Plugins}
  alias MishkaAutomation.Channels.{Heard, Message}
  alias MishkaAutomation.Test.ChatPlatform
  alias MishkaAutomation.Test.Hooks.{TakesEverything, TakesOrders}

  @base %{
    event_id: "7",
    site_id: "0191a404-dd52-72b1-9915-e52dca1e8e9c",
    account_id: "0191a404-dd52-72b1-9915-e52dca1e8e9d",
    platform: "probe.chat",
    room: %{external_id: "r1"},
    from: %{external_id: "41"},
    at: ~U[2026-12-23 09:00:00Z]
  }

  defp heard(attrs), do: @base |> Map.merge(attrs) |> Heard.builder()

  defp heard!(attrs) do
    {:ok, heard} = heard(attrs)
    heard
  end

  defp fields({:error, errors}), do: errors |> List.wrap() |> Enum.map(& &1.field)

  describe "what was heard" do
    test "names who did it, and a guest until their account is linked" do
      assert %{from: %{user_id: nil}, room: %{kind: :group}, text: ""} = heard!(%{kind: :mention})
      assert [:from] = fields(heard(%{kind: :mention, from: nil}))
      assert {:ok, %{from: nil}} = heard(%{kind: :added, from: nil})
    end

    test "a press names its button and its message, and a command its name" do
      assert [:press] = fields(heard(%{kind: :press}))
      assert {:error, _no_message} = heard(%{kind: :press, press: %{action: "yes"}})
      assert {:ok, _press} = heard(%{kind: :press, press: %{action: "yes", message_id: "m1"}})
      assert [:command] = fields(heard(%{kind: :command, text: "7"}))
    end

    test "keeps its short-lived handle out of a log line" do
      refute inspect(heard!(%{kind: :direct, handle: "short-lived"})) =~ "short-lived"
    end

    test "refuses no room, a kind and a field it does not know" do
      assert [:room] = fields(heard(%{kind: :direct, room: nil}))
      assert {:error, _unknown} = heard(%{kind: :shout})
      assert {:error, _unknown} = heard(%{kind: :direct, address: "203.0.113.9"})
    end
  end

  describe "a message" do
    test "has buttons that open an address or answer, never both and never neither" do
      yes = %{label: "Approve", action: "c:1:yes", tone: :yes}
      open = %{label: "Open it", url: "https://site.test/posts/1"}

      assert {:ok, %{buttons: [%{tone: :yes}, %{tone: :plain}]}} =
               Message.builder(%{text: "Publish?", buttons: [yes, open]})

      for button <- [
            Map.merge(yes, open),
            %{label: "Nothing"},
            %{label: "Plain", url: "http://site.test"},
            %{label: "Script", url: "javascript:alert(1)"},
            %{yes | action: String.duplicate("é", 33)}
          ],
          do: assert({:error, _why} = Message.builder(%{text: "Publish?", buttons: [button]}))
    end

    test "says something" do
      assert {:error, _empty} = Message.builder(%{text: "  "})
    end
  end

  describe "who takes it" do
    test "the first hook that wants it, and nobody when none does" do
      order = heard!(%{kind: :command, command: "order", text: "12"})
      assert Channels.heard(order) == nil

      :ok = plug_in(Events.channel_heard(), TakesOrders, %{priority: 10})
      assert Channels.heard(order) == %{by: "probe", note: "Order 12 was read."}
      assert Channels.heard(heard!(%{kind: :direct, text: "Hi"})) == nil

      :ok = plug_in(Events.channel_heard(), TakesEverything, %{priority: 90})
      assert %{by: "probe"} = Channels.heard(order)
      assert %{by: "last"} = Channels.heard(heard!(%{kind: :direct, text: "Hi"}))
    end
  end

  describe "a send" do
    test "is refused with a sentence: an unknown room, a message not well made, a key too long" do
      site_id = Ash.UUID.generate()
      say = &Channels.deliver(site_id, Ash.UUID.generate(), &1, &2)

      assert {:error, "This site has no such chat room."} = say.(%{text: "Hi"}, "run:1")
      assert {:error, "This message cannot be sent" <> _rest} = say.(%{text: ""}, "run:1")
      assert {:error, "A message needs a key" <> _rest} = say.(%{text: "Hi"}, "")

      assert {:error, "A message needs a key" <> _rest} =
               say.(%{text: "Hi"}, String.duplicate("k", 201))
    end
  end

  test "a platform is found by its key while its extension is on" do
    assert Plugins.fetch(:platforms, "probe.chat") == :error
    :ok = plug_in(:platforms, ChatPlatform.Hook)
    assert {:ok, ChatPlatform} = Plugins.fetch(:platforms, "probe.chat")
  end
end
