# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ChatPlatform do
  @moduledoc """
  A chat platform as an extension would write one (`MishkaAutomation.Channels.Platform`): it signs
  the time and the body, tells one event a request, and hands what it sends to the test.
  """

  alias MishkaAutomation.Channels.{Heard, Proof}
  alias MishkaAutomation.Channels.Platform.Guide

  defmodule Settings do
    @moduledoc "What an account of `MishkaAutomation.Test.ChatPlatform` needs."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :signing, String.t(), enforce: true, derives: "validate(string, not_empty)"
    end
  end

  use MishkaAutomation.Channels.Platform,
    key: "probe.chat",
    label: "Probe chat",
    summary: "Rooms and direct messages of the probe chat.",
    settings: Settings,
    secrets: [:signing],
    makes: [:made],
    listens: [:webhook],
    hears: [:direct, :press],
    text_limit: 20

  defmodule Hook do
    @moduledoc "Adds `MishkaAutomation.Test.ChatPlatform` to the chat platforms."
    use MishkaInstaller.Event.Hook, event: "automation:channel:platforms", initial: %{}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.ChatPlatform]}}
  end

  @doc "The headers this platform sends with `body` at `at`, signed with `secret`."
  @spec signed(String.t(), String.t(), DateTime.t()) :: map()
  def signed(body, secret, at) do
    time = at |> DateTime.to_unix() |> to_string()
    proof = :hmac |> :crypto.mac(:sha256, secret, [time, ":", body]) |> Base.encode16()
    %{"x-probe-time" => time, "x-probe-signature" => proof}
  end

  @impl true
  def verify(request, %{secrets: secrets}) do
    time = request.headers["x-probe-time"]

    with :ok <- Proof.fresh(time, request.at),
         do:
           Proof.hmac(request.headers["x-probe-signature"], secrets[:signing], [
             time,
             ":",
             request.body
           ])
  end

  @impl true
  def heard(request, account) do
    request.body
    |> JSON.decode!()
    |> told(request, account)
  end

  defp told(%{"typing" => _who}, _request, _account), do: {:ok, []}

  defp told(event, request, account) do
    {:ok, heard} =
      %{
        event_id: event["id"],
        site_id: account.site_id,
        account_id: account.id,
        platform: account.platform,
        at: request.at,
        room: %{external_id: event["room"], kind: :direct},
        from: %{external_id: event["who"]}
      }
      |> Map.merge(said(event))
      |> Heard.builder()

    {:ok, [heard]}
  end

  defp said(%{"button" => action, "on" => message_id}),
    do: %{kind: :press, press: %{action: action, message_id: message_id}}

  defp said(%{"text" => text}), do: %{kind: :direct, text: text}

  @doc "Two steps: the secret, and then the probe chat tests the address."
  @impl true
  def guide(account) do
    Guide.builder(%{
      arrive: "Messages arrive by a webhook",
      paste: "the signing secret",
      time: "about a minute",
      lead: "You make the bot at Probe chat.",
      proof: "Probe chat signs every request.",
      header: "x-probe-signature",
      limits: ["20 characters a message"],
      ways: [
        %{
          key: "meant",
          title: "Only what is meant for it",
          text: "Nothing else.",
          open: "no connection kept open",
          footer: "Nothing keeps a connection open.",
          hears: [%{text: "Direct messages", answer: :yes}]
        }
      ],
      steps: [
        %{
          kind: :fields,
          title: "Paste the secret",
          text: "It is sealed.",
          fields: [%{key: "signing", label: "Signing secret"}]
        },
        %{
          kind: :wait,
          waits_for: :handshake,
          title: "Probe chat checks the address",
          text: "Paste it there.",
          code_title: "The address",
          code: account.address,
          waiting: "Waiting for the test",
          got: "Probe chat tested the address"
        }
      ]
    })
  end

  @impl true
  def check(%{secrets: %{signing: "refused" <> _rest}}),
    do: {:error, "Probe chat does not know this secret."}

  def check(%{secrets: %{signing: "bot-" <> _rest = signing}}),
    do: {:ok, %{external_id: signing, name: "Probe", found: ["It is Probe"]}}

  def check(_account), do: {:ok, %{external_id: "bot-1", name: "Probe", found: ["It is Probe"]}}

  @impl true
  def setup(account) do
    Kernel.send(self(), {:chat_set_up, account})
    {:ok, ["The address is known"]}
  end

  @impl true
  def teardown(account) do
    Kernel.send(self(), {:chat_ended, account})
    {:error, "Probe chat is down."}
  end

  @impl true
  def handshake(%{body: ~s({"test":) <> _rest = body}, _account),
    do: {:reply, 200, "text/html", body}

  def handshake(_request, _account), do: :none

  @impl true
  def render(message, _account) do
    message.text
    |> String.graphemes()
    |> Enum.chunk_every(20)
    |> Enum.map(&%{"text" => Enum.join(&1)})
  end

  @impl true
  def send(payload, room, _account) do
    Kernel.send(self(), {:chat_sent, room, payload})
    {:ok, "m1"}
  end

  @impl true
  def link_hint(code, _account), do: %{text: "Send #{code} to the bot.", url: nil}
end
