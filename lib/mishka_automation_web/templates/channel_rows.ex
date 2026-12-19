# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ChannelRows do
  @moduledoc """
  The rows of the Settings page's own chat channels (#191), the template of
  `MishkaAutomation.Channel`'s `:channels` table: one card a channel, the newest first, in the
  look of the platforms above it: its name with the Custom chip, how it is sent
  (`POST /v2/messages`), its connection, and for a master on All sites its site. Pressing a row
  asks the Chat channels part (`MishkaAutomationWeb.Settings.Channels`, `edit`) to open its edit
  window.

  ## Test ids

  `settings-custom-channel` (with `data-key`), `settings-custom-chip`,
  `settings-custom-channel-site`, `channel-skeleton`, `channel-empty`, `channel-search`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:filter, :paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @part "#settings-section-channels"

  @impl true
  def name, do: :channel_rows

  @impl true
  def label, do: gettext("Chat channels")

  @impl true
  def icon, do: "hero-chat-bubble-left-right"

  @impl true
  def description, do: gettext("One card a chat channel the site made")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:q, Helpers.filter_value(state, :q))

    ~H"""
    <div id={@static.id} data-testid="channel-table">
      <form
        id={"#{@static.id}-filter"}
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
        role="search"
        class="pb-2.5"
      >
        <div class="relative max-w-[320px]">
          <input
            type="text"
            name="q"
            value={@q || ""}
            placeholder={gettext("Search by name or connection…")}
            aria-label={gettext("Search the channels")}
            phx-debounce="300"
            data-testid="channel-search"
            class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white pr-[13px] pl-[34px] text-[12.5px] font-medium text-[#3a382f] outline-none"
          />
          <span class="pointer-events-none absolute top-2.5 left-[11px] flex text-[#6f6d68]">
            <Components.glyph name="search" size={15} />
          </span>
        </div>
      </form>

      <div :if={@loading?} class="mk-late flex flex-col gap-[7px]" data-testid="channel-skeleton">
        <span :for={_ <- 1..2} class="mk-skel h-[54px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-[7px]", @loading? && "mk-stale"]}
        data-testid="channel-rows"
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>

      <div
        :if={@empty? and !@failed? and !@loading?}
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center"
        data-testid="channel-empty"
      >
        <div class={["text-[13px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("No channel of your own yet")}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("Add a channel to send messages through a connection of this site, without code.")}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center py-3">
        <Shared.render_load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more channels")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    channel = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(channel))
      |> assign(:site, MishkaAutomationWeb.Helpers.row_site(channel, assigns.state))
      |> assign(:edit, JS.push("edit", value: %{id: channel.id}, target: @part))
      |> assign(:key, MishkaAutomation.Channel.key(channel))

    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={@edit}
      class={[
        "mk-card flex w-full cursor-pointer items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-start",
        @new? && "mk-new"
      ]}
      data-testid="settings-custom-channel"
      data-key={@key}
    >
      <Frame.tile tone={:g} icon="chat" size={34} />
      <span class="min-w-0 flex-auto">
        <span class="flex flex-wrap items-center gap-1.5">
          <span class="text-[13px] font-bold text-[#17161a]">{@record.name}</span>
          <Frame.pill tone={:mute} label={gettext("Custom")} testid="settings-custom-chip" />
        </span>
        <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]" dir="ltr">
          {MishkaAutomation.Channel.sent_as(@record)}
        </span>
      </span>
      <span
        :if={@site}
        class="text-[11.5px] font-semibold text-[#6f6d68]"
        data-testid="settings-custom-channel-site"
      >
        {@site}
      </span>
      <span class="text-[11.5px] font-medium text-[#6f6d68] max-sm:hidden">
        {@record.connection}
      </span>
      <span class="inline-flex text-[#a8a5a0]"><Components.glyph name="chevr" size={14} /></span>
    </button>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-[7px]" data-testid="channel-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[54px] rounded-xl"></span>
    </div>
    """
  end
end
