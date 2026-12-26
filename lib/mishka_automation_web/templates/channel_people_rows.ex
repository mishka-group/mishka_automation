# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ChannelPeopleRows do
  @moduledoc """
  The rows of "Linked people" on the page of a chat platform (#60, design board Channel), the
  template of `MishkaAutomation.ChannelIdentity`'s table: who somebody of the chat is on this site,
  since when, and "Unlink" for whoever may.

  The page answers `unlink` (with `id`) and `people_retry`.

  ## Test ids

  `channel-person` (with `data-person`), `channel-person-unlink`, `channel-people-loading`,
  `channel-people-error`, `channel-people-retry`, `channel-people-none`, `channel-people-more`.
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

  @impl true
  def name, do: :channel_people_rows

  @impl true
  def label, do: gettext("Linked people")

  @impl true
  def icon, do: "hero-users"

  @impl true
  def description, do: gettext("One row a person of a chat")

  @impl true
  def render(assigns) do
    state = assigns.state
    counts = Shared.table_counts(state)

    assigns =
      assigns
      |> assign(:shown, counts.shown)
      |> assign(:more?, counts.more?)
      |> assign(:loading?, state.loading in [:initial, :loading] and state.loading_type != :more)
      |> assign(:failed?, state.loading == :error and counts.shown == 0)

    ~H"""
    <div id={@static.id}>
      <Components.list_state
        :if={@loading? and @shown == 0}
        status={:loading}
        testid="channel-people-loading"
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
        title={gettext("The people could not be read")}
        text={gettext("Nothing was changed. Try again in a moment.")}
        testid="channel-people-error"
      >
        <:action>
          <Components.action_button phx-click="people_retry" data-testid="channel-people-retry">
            {gettext("Try again")}
          </Components.action_button>
        </:action>
      </Components.list_state>
      <Components.list_state
        :if={!@loading? and !@failed? and @shown == 0}
        status={:empty}
        title={gettext("Nobody is linked yet")}
        text={gettext("Everybody there is a guest until they send a code you make here.")}
        testid="channel-people-none"
      />
      <div :if={@more?} class="flex justify-center py-3" data-testid="channel-people-more">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show 10 more")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    assigns = assign(assigns, :new?, TableTemplate.just_arrived?(assigns.record))

    ~H"""
    <div
      id={@id}
      class={[
        "flex flex-wrap items-center gap-2.5 border-b border-[#f0efea] px-5 py-[11px]",
        @new? && "mk-new"
      ]}
      data-testid="channel-person"
      data-person={@record.user_id}
    >
      <span class="min-w-0 flex-[1_1_180px]">
        <span class="block truncate text-[13px] font-bold text-[#17161a]">
          {@record.person_name || gettext("Somebody")}
        </span>
        <span class="mt-0.5 block truncate text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("{$name} on {$account}",
            name: @record.name || @record.external_id,
            account: Parts.account_name(%{name: @record.account_name})
          )}
        </span>
      </span>
      <Components.chip :if={not @record.account_on?} testid="channel-person-off">
        {gettext("not connected")}
      </Components.chip>
      <span class="text-[11.5px] font-medium text-[#6f6d68]">
        <Parts.moment at={@record.inserted_at} />
      </span>
      <Components.action_button
        phx-click="unlink"
        phx-value-id={@record.id}
        data-testid="channel-person-unlink"
      >
        {gettext("Unlink")}
      </Components.action_button>
    </div>
    """
  end

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="channel-people-loading" />
    """
  end
end
