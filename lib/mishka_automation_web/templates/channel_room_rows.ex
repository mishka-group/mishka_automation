# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ChannelRoomRows do
  @moduledoc """
  The rows of "Rooms" on the page of a chat platform (#60, design board Channel), the template of
  `MishkaAutomation.ChannelRoom`'s table: one row a room with what it is, its account, who lives
  there with how an answer goes out, and when something was last heard. A press opens the form of the room.

  The page answers `room` (with `id`) and `rooms_retry`. Below 980px a row is a card
  (`MishkaAutomationWeb.Components.card_mode/1`).

  ## Test ids

  `channel-room-lives`, `channel-room-replies`, `channel-room` (with `data-room`), `channel-room-paused`, `channel-room-quiet`, `channel-room-out`,
  `channel-rooms-loading`, `channel-rooms-error`, `channel-rooms-retry`, `channel-rooms-none`,
  `channel-rooms-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,2fr)_minmax(0,1.1fr)_130px_110px] items-center gap-3"

  @impl true
  def name, do: :channel_room_rows

  @impl true
  def label, do: gettext("Rooms")

  @impl true
  def icon, do: "hero-hashtag"

  @impl true
  def description, do: gettext("One row a room of a chat")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <div class={Components.card_mode(:frame)}>
        <div class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
          Components.card_mode(:head)
        ]}>
          <span>{gettext("Room")}</span>
          <span>{gettext("Who lives there")}</span>
          <span>{gettext("Answers")}</span>
          <span>{gettext("Last heard")}</span>
        </div>
        <Components.list_state
          :if={@loading? and @shown == 0}
          status={:loading}
          testid="channel-rooms-loading"
        />
        <div id={"#{@static.id}-rows"} phx-update="stream" class={[@loading? && "opacity-60"]}>
          <.render_item
            :for={{id, record} <- @stream}
            id={id}
            record={record}
            static={@static}
            state={@state}
          />
        </div>
        <Components.list_state
          :if={@failed?}
          status={:error}
          title={gettext("The rooms could not be read")}
          text={gettext("Nothing was changed. Try again in a moment.")}
          testid="channel-rooms-error"
        >
          <:action>
            <Components.action_button phx-click="rooms_retry" data-testid="channel-rooms-retry">
              {gettext("Try again")}
            </Components.action_button>
          </:action>
        </Components.list_state>
        <Components.list_state
          :if={!@loading? and !@failed? and @shown == 0}
          status={:empty}
          title={gettext("No room yet")}
          text={gettext("Add the bot to a group or write to it. The room appears here by itself.")}
          testid="channel-rooms-none"
        />
      </div>
      <div :if={@more?} class="flex justify-center py-3" data-testid="channel-rooms-more">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show 20 more")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:new?, TableTemplate.just_arrived?(assigns.record))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click="room"
      phx-value-id={@record.id}
      class={[
        @grid,
        "mk-row w-full cursor-pointer border-0 border-b border-[#f0efea] bg-white px-5 py-[11px] text-left text-[#1b1a18]",
        Components.card_mode(:row),
        @new? && "mk-new"
      ]}
      data-testid="channel-room"
      data-room={@record.id}
    >
      <span class={["min-w-0", Components.card_mode(:wide)]}>
        <span class="flex flex-wrap items-center gap-1.5">
          <span class="text-[13px] font-bold text-[#17161a]">{Parts.room_name(@record)}</span>
          <Components.chip :if={@record.paused_at} testid="channel-room-paused">
            {gettext("paused")}
          </Components.chip>
          <Components.chip :if={@record.mentions_only?} testid="channel-room-quiet">
            {gettext("mentions only")}
          </Components.chip>
          <Components.chip :if={@record.out_at} testid="channel-room-out">
            {gettext("left")}
          </Components.chip>
          <Components.chip :if={not @record.account_on?} testid="channel-room-off">
            {gettext("not connected")}
          </Components.chip>
        </span>
        <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("{$kind} of {$account}",
            kind: Parts.room_kind(@record.kind),
            account: Parts.account_name(%{name: @record.account_name})
          )}
        </span>
      </span>
      <span class={["min-w-0 text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Who lives there")}</Components.card_label>
        <Components.chip
          :if={@record.lives_here}
          class="max-w-full !whitespace-normal"
          testid="channel-room-lives"
        >
          {@record.lives_here}
        </Components.chip>
        <span :if={is_nil(@record.lives_here)} data-testid="channel-room-lives">
          {gettext("nobody")}
        </span>
      </span>
      <span class={["min-w-0", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Answers")}</Components.card_label>
        <Components.pill entry={Parts.replies(@record)} testid="channel-room-replies" />
      </span>
      <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
        <Components.card_label>{gettext("Last heard")}</Components.card_label>
        <Parts.moment at={@record.seen_at} />
      </span>
    </button>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="channel-rooms-loading" />
    """
  end
end
