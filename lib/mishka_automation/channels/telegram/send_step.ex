# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram.SendStep do
  @moduledoc """
  The step type "Send a Telegram message" (#17, #47), the one Telegram brings with it: a message in
  one of the site's rooms on Telegram, with a button that opens a page. A step that only needs words
  in any chat is "Send a message to a channel" (`MishkaAutomation.StepType.SendMessage`).

  It shows Telegram's rooms alone. The message goes in the room's queue under the step's own key, so
  it is sent once, however often the step runs. A site that switched Telegram off shows this step as
  a missing step type, and publishes no workflow that holds it.
  """

  use MishkaAutomation.StepType,
    key: "telegram.send_message",
    label: "Send a Telegram message",
    summary: "Writes in a room of your bot on Telegram, with a button that opens a page.",
    kind: :tool,
    family: "messages",
    effect: :outside,
    repeat: :keyed,
    outcomes: ["sent"],
    settings: MishkaAutomation.Channels.Telegram.SendStep.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Channels
  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.StepType.SendMessage.Room
  alias MishkaAutomation.Tools.Handed

  @platform "telegram"

  defmodule Settings do
    @moduledoc "The room, the text and the button; `{{path}}` in them takes a value of the run."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :button} do
      field :room, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=80)"

      field :text, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"

      field :button, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=64])"

      field :button_url, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"
    end

    @doc false
    def button(attrs) do
      case {blank?(attrs[:button]), blank?(attrs[:button_url])} do
        {same, same} ->
          {:ok, attrs}

        {false, true} ->
          refuse(:button_url, gettext("Say which page the button opens."))

        {true, false} ->
          refuse(:button, gettext("Say what the button is called."))
      end
    end

    defp blank?(value), do: value in [nil, ""]

    defp refuse(field, message),
      do: {:error, %{field: field, action: :main_validator, message: message}}
  end

  defmodule Output do
    @moduledoc "What the step hands on: the message in its room's queue."
    use GuardedStruct

    guardedstruct do
      field :delivery, String.t(),
        derives: "validate(string)",
        doc: "The id of the message in its room's queue."

      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "bot, chat, group, channel, post"

  @impl MishkaAutomation.StepType
  @doc "The id of the message."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      room: gettext("Room"),
      text: gettext("Text"),
      button: gettext("Button"),
      button_url: gettext("The page it opens")
    }

  @impl MishkaAutomation.StepType
  @doc "The Setup's keys in the builder: Room, a search picker of the site's rooms on Telegram, then the settings' own."
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    room = [
      name: :room,
      type: :select,
      mode: :search,
      options: Rooms.options(context[:site_id], context[:actor], @platform),
      label: gettext("Room"),
      span: 2
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :room))

    [room | rest]
  end

  @impl MishkaAutomation.StepType
  @doc "What to set up before a try: a room the site does not have on Telegram."
  def sandbox_warnings(settings, context) do
    case room(settings, context) do
      nil -> [missing()]
      _room -> []
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The message a sandbox run writes down. Nothing is sent."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context) do
    case room(settings, context) do
      nil -> %{"room" => settings.room, "missing" => true}
      room -> Map.put(written(settings, context[:data] || %{}), "room", Room.name(room))
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The message as the card a person lets the step run on says it; nil for a room that is not there. One read."
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it sends")

    with %{} = room <- room(settings, context) do
      name = Room.name(room)
      message = said(name, written(settings, Lines.received(data)))

      %{
        prompt: plain("default", gettext_noop("A message in {$room}"), room: name),
        body: message |> Handed.lines(place) |> Enum.join("\n"),
        look: Handed.listed(message, place),
        handed: Handed.seal([room.id, written(settings, data)])
      }
    end
  end

  defp said(room, written) do
    for {name, value} <- [
          {gettext("Room"), room},
          {gettext("Text"), written["text"]},
          {gettext("Button"), written["button"]},
          {gettext("The page it opens"), written["button_url"]}
        ],
        value != "",
        do: {name, value}
  end

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    written = written(settings, Map.get(params, :input) || %{})

    with %{} = room <- room(settings, context),
         {:ok, delivery} <-
           Channels.deliver(
             room.site_id,
             room.id,
             %{text: written["text"], buttons: buttons(written)},
             context[:key] || Ash.UUIDv7.generate()
           ) do
      line =
        Made.line(
          plain("default", gettext_noop("A message for {$room}"), room: Room.name(room)),
          plain("default", gettext_noop("in its queue"), [])
        )

      {:ok, %{outcome: "sent", output: %{"delivery" => delivery, "made" => [line]}}}
    else
      nil -> {:error, %{message: missing(), retryable: false}}
      {:error, sentence} -> {:error, %{message: sentence, retryable: false}}
    end
  end

  defp buttons(%{"button" => ""}), do: []
  defp buttons(%{"button" => label, "button_url" => url}), do: [%{label: label, url: url}]

  defp room(%{room: key}, context) do
    case Rooms.fetch(context[:site_id], key) do
      %{account: %{platform: @platform}} = room -> room
      _none_or_another_chat -> nil
    end
  end

  defp written(settings, data),
    do: %{
      "text" => Helpers.written(settings.text, data),
      "button" => Helpers.written(settings.button, data),
      "button_url" => Helpers.written(settings.button_url, data)
    }

  defp missing,
    do:
      gettext(
        "This site has no such room on Telegram. Pick one of its rooms in the step's Setup."
      )
end
