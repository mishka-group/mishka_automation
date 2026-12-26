# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.ChannelCodeRows do
  @moduledoc """
  The rows of "Codes that wait" on the page of a chat platform (#48, #60), the template of
  `MishkaAutomation.ChannelLinkCode`'s table: for whom a code is, who made it, how often it was used and when it
  ends. The code itself is shown to nobody again.

  The page answers `end_code` (with `id`) and `codes_retry`.

  ## Test ids

  `channel-code-row` (with `data-for`), `channel-code-end`, `channel-code-uses`, `channel-codes-loading`,
  `channel-codes-error`, `channel-codes-retry`, `channel-codes-none`, `channel-codes-more`.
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
  def name, do: :channel_code_rows

  @impl true
  def label, do: gettext("Codes that wait")

  @impl true
  def icon, do: "hero-link"

  @impl true
  def description, do: gettext("One row a link code that still works")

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
        testid="channel-codes-loading"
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
        title={gettext("The codes could not be read")}
        text={gettext("Nothing was changed. Try again in a moment.")}
        testid="channel-codes-error"
      >
        <:action>
          <Components.action_button phx-click="codes_retry" data-testid="channel-codes-retry">
            {gettext("Try again")}
          </Components.action_button>
        </:action>
      </Components.list_state>
      <p
        :if={!@loading? and !@failed? and @shown == 0}
        class="m-0 px-5 pb-4 text-xs font-medium text-[#6f6d68]"
        data-testid="channel-codes-none"
      >
        {gettext("No code waits to be used.")}
      </p>
      <div :if={@more?} class="flex justify-center py-3" data-testid="channel-codes-more">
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
        "flex flex-wrap items-center gap-2.5 border-b border-[#f0efea] px-5 py-[11px] last:border-0",
        @new? && "mk-new"
      ]}
      data-testid="channel-code-row"
      data-for={@record.user_id || "any"}
    >
      <span class="min-w-0 flex-[1_1_180px]">
        <span class="block truncate text-[13px] font-bold text-[#17161a]">{whom(@record)}</span>
        <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("made by {$name}, on {$account}",
            name: @record.maker_name || gettext("Somebody"),
            account: Parts.account_name(%{name: @record.account_name})
          )}
        </span>
      </span>
      <Components.chip :if={is_nil(@record.user_id)} testid="channel-code-uses">
        {gettext("{$used} of {$uses} used", used: @record.used, uses: @record.uses)}
      </Components.chip>
      <span class="text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("ends")} <Parts.moment at={@record.until} />
      </span>
      <Components.action_button
        phx-click="end_code"
        phx-value-id={@record.id}
        data-testid="channel-code-end"
      >
        {gettext("End it")}
      </Components.action_button>
    </div>
    """
  end

  @doc "For whom a code is, in words."
  @spec whom(map()) :: String.t()
  def whom(%{user_id: nil}), do: gettext("Whoever has the code")
  def whom(record), do: record.person_name || gettext("Somebody")

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="channel-codes-loading" />
    """
  end
end
