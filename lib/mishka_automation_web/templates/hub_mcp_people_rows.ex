# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubMcpPeopleRows do
  @moduledoc """
  The rows of One MCP's People tab (#188, design board MCP, People), the template of
  `MishkaAutomation.HubMcpPerson`'s `:hub_mcp_people` table: each person on the MCP's list, named as
  the reader may see them (`MishkaAutomation.Resources.Calculations.PersonShown`), with
  their live keys and sign-ins on it ("no key yet" with none), when one was last used, their
  calls on it today (`MishkaAutomation.Resources.Calculations.HubMcpPersonNumbers`), when they
  were added, and Take off the list (the page's `hub_mcp_person_off`, for the hub's manage area).

  Below 980px a row stacks: the person over their numbers, the button last.

  ## Test ids

  `hub-mcp-people-table`, `hub-mcp-person` (with `data-user`), `hub-mcp-person-name` (a link to
  the person's Agent access tab), `hub-mcp-person-address` (none for a master a site admin may not name),
  `hub-mcp-person-keys`, `hub-mcp-person-used`, `hub-mcp-person-calls` (`data-calls`),
  `hub-mcp-person-off`, `hub-mcp-people-empty`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaAutomationWeb.PersonLink
  alias MishkaAutomationWeb.Settings.ConnectionCells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid-cols-[minmax(0,1.6fr)_120px_110px_90px_100px_minmax(130px,auto)]"

  @impl true
  def name, do: :hub_mcp_people_rows

  @impl true
  def label, do: gettext("The people on its list")

  @impl true
  def icon, do: "hero-users"

  @impl true
  def description, do: gettext("One row a person on the list of an MCP")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:grid, @grid)

    ~H"""
    <div id={@static.id} data-testid="hub-mcp-people-table">
      <div class={[
        "grid gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[980px]:hidden",
        @grid
      ]}>
        <span>{gettext("Person")}</span>
        <span>{gettext("Keys and sign-ins")}</span>
        <span>{gettext("Last used")}</span>
        <span>{gettext("Calls today")}</span>
        <span>{gettext("Added")}</span>
        <span></span>
      </div>

      <div :if={@loading?} class="mk-late flex flex-col gap-2 px-5 py-3">
        <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div id={"#{@static.id}-rows"} phx-update="stream" class={[@loading? && "mk-stale"]}>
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
        class="mx-5 my-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="hub-mcp-people-empty"
      >
        {gettext("Nobody is on its list yet. Add the people who may use it.")}
      </div>

      <div :if={@state.has_more?} class="flex justify-center py-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more people")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    person = assigns.record

    numbers =
      (is_map(person.numbers) && person.numbers) || %{keys: 0, last_used_at: nil, calls: 0}

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:new?, TableTemplate.just_arrived?(person))
      |> assign(:numbers, numbers)
      |> assign(:manage?, McpWindow.manage?(assigns.state.current_user))
      |> assign(:who, who(person))

    ~H"""
    <div
      id={@id}
      class={[
        "grid items-center gap-3 border-b border-[#f4f3ef] px-5 py-3 max-[980px]:grid-cols-2 max-[980px]:gap-y-2",
        @grid,
        @new? && "mk-in"
      ]}
      data-testid="hub-mcp-person"
      data-user={@record.user_id}
    >
      <span class="min-w-0 max-[980px]:col-span-2">
        <PersonLink.name
          id={@record.person && @record.user_id}
          name={@who.name}
          viewer={@state.current_user}
          tab="automation.person.agent_access"
          class="block truncate text-[13px] font-bold text-[#17161a]"
          link_class="no-underline hover:underline"
          data-testid="hub-mcp-person-name"
        />
        <span
          :if={@who.address}
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="hub-mcp-person-address"
        >
          {@who.address}
        </span>
      </span>
      <span data-testid="hub-mcp-person-keys" data-keys={@numbers.keys}>
        <span
          :if={@numbers.keys == 0}
          class="inline-flex rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54]"
        >
          {gettext("no key yet")}
        </span>
        <span :if={@numbers.keys > 0} class="text-[13px] font-semibold text-[#17161a]">
          {Localized.number(@numbers.keys)}
        </span>
      </span>
      <span class="text-xs font-medium text-[#3a382f]" data-testid="hub-mcp-person-used">
        {(@numbers.last_used_at && ConnectionCells.last_used_text(@numbers.last_used_at)) ||
          gettext("never")}
      </span>
      <span
        class="text-[13px] font-semibold text-[#17161a]"
        data-testid="hub-mcp-person-calls"
        data-calls={@numbers.calls}
      >
        {Localized.number(@numbers.calls)}
      </span>
      <span class="text-xs font-medium text-[#6f6d68]">
        {Localized.date(@record.inserted_at, :MMMd)}
      </span>
      <span class="flex justify-end max-[980px]:col-span-2 max-[980px]:justify-start">
        <button
          :if={@manage?}
          type="button"
          phx-click="hub_mcp_person_off"
          phx-value-id={@record.id}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[9px] border border-[#f0d5dc] bg-white px-3 text-xs font-bold text-[#a23a52]"
          data-testid="hub-mcp-person-off"
        >
          {gettext("Take off the list")}
        </button>
      </span>
    </div>
    """
  end

  # The person as the read's `person` names them for the reader; none for an account that is gone.
  defp who(%{person: %{name: _name} = person}), do: person
  defp who(_row), do: %{name: gettext("A person no longer here"), address: nil}

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2">
      <span :for={_ <- 1..2} class="mk-skel h-[46px] rounded-xl"></span>
    </div>
    """
  end
end
