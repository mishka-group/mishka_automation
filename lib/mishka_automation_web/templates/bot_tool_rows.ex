# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.BotToolRows do
  @moduledoc """
  "Tools it may call" on a bot's page (#59, design board Bot), the template of `MishkaAutomation.BotTool`'s table
  (`MishkaAutomation.Resources.Fragments.BotToolAdmin`): a row a tool with its policy for this bot, how often it
  called it today, and a button that takes it away. A press on the name opens the tool in the Library.

  Its buttons send the page `tool_policy` (`id`, `policy`) and `ask_take_tool` (`id`), which
  `MishkaAutomationWeb.Bots.Uses` answers; only for whoever may change a bot that is not archived (`may_write?`,
  read from the table's page state).

  ## Test ids

  `bot-tool` (with `data-tool`, `data-policy`), `bot-tool-policy-<alone|ask|never>`, `bot-tool-take`,
  `bot-tools-loading`, `bot-tools-error`, `bot-tools-empty`, `bot-tools-more`; in a row the `data-role`s `why` and
  `calls`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[minmax(0,1fr)_max-content_84px_34px] items-center gap-3 max-[980px]:grid-cols-1 max-[980px]:gap-2"

  @impl true
  def name, do: :bot_tool_rows

  @impl true
  def label, do: gettext("Tools")

  @impl true
  def icon, do: "hero-wrench"

  @impl true
  def description, do: gettext("One row a tool, with its policy for this bot")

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
      <div
        :if={@shown > 0}
        class={[
          @grid,
          "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.05em] text-[#6f6d68] max-[980px]:hidden"
        ]}
        aria-hidden="true"
      >
        <span>{gettext("Tool")}</span>
        <span>{gettext("Policy for this bot")}</span>
        <span class="text-end">{gettext("Calls today")}</span>
        <span></span>
      </div>
      <Components.list_state
        :if={@loading? and @shown == 0}
        status={:loading}
        testid="bot-tools-loading"
      />
      <div id={"#{@static.id}-rows"} phx-update="stream" class={@loading? && "opacity-60"}>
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
        title={gettext("The tools could not be read")}
        text={gettext("Nothing was changed. Load the page again in a moment.")}
        testid="bot-tools-error"
      />
      <Components.list_state
        :if={!@loading? and !@failed? and @shown == 0}
        status={:empty}
        title={gettext("It has no tool")}
        text={gettext("It can only think and answer. Give it a tool to let it read or do something.")}
        testid="bot-tools-empty"
      />
      <div :if={@more?} class="flex justify-center py-3" data-testid="bot-tools-more">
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
    tool = assigns.record

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:new?, TableTemplate.just_arrived?(tool))
      |> assign(:may_write?, Page.may_write?(assigns.state.current_user))
      |> assign(
        :options,
        for({value, label} <- Page.policies(), do: %{value: to_string(value), label: label})
      )

    ~H"""
    <div
      id={@id}
      class={[@grid, "mk-row border-b border-[#f0efea] px-5 py-[9px]", @new? && "mk-new"]}
      data-testid="bot-tool"
      data-tool={@record.name}
      data-policy={@record.policy}
    >
      <span class="min-w-0">
        <.link
          navigate={Routes.tool_path(@record.name, nil, @record.site_id)}
          class={[
            Components.mono_font(),
            "text-xs font-semibold text-[#17161a] no-underline [overflow-wrap:anywhere]"
          ]}
        >
          {@record.name}
        </.link>
        <span
          :if={@record.why || @record.given_by_name}
          class="block text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]"
          data-role="why"
        >
          {why(@record)}
        </span>
      </span>
      <Components.segmented
        :if={@may_write?}
        options={@options}
        value={to_string(@record.policy)}
        event={"tool_policy:" <> @record.id}
        param="policy"
        label={gettext("Policy of {$tool} for this bot", tool: @record.name)}
        testid="bot-tool-policy"
      />
      <Components.chip :if={!@may_write?}>{Page.policies()[@record.policy]}</Components.chip>
      <span
        class={[Components.mono_font(), "text-end text-xs text-[#5c5a54] max-[980px]:text-start"]}
        title={gettext("Calls today")}
        data-role="calls"
      >
        {@record.calls_today}
        <span class="min-[981px]:hidden">{gettext("calls today")}</span>
      </span>
      <Components.action_button
        :if={@may_write?}
        icon="x"
        class="h-7! w-7! justify-center px-0!"
        phx-click="ask_take_tool"
        phx-value-id={@record.id}
        aria-label={gettext("Take {$tool} away", tool: @record.name)}
        title={gettext("Take this tool away")}
        data-testid="bot-tool-take"
      />
    </div>
    """
  end

  defp why(%{why: nil, given_by_name: name}), do: gettext("Given by {$name}", name: name)
  defp why(%{why: why, given_by_name: nil}), do: why

  defp why(%{why: why, given_by_name: name}),
    do: gettext("{$why} Given by {$name}.", why: why, name: name)

  @impl true
  def render_loading(assigns) do
    ~H"""
    <Components.list_state status={:loading} testid="bot-tools-loading" />
    """
  end
end
