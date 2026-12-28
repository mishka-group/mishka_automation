# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.HubSignInRows do
  @moduledoc """
  The rows of the sign-ins at outside servers, the template of `MishkaAutomation.HubSignIn`'s
  `:hub_sign_ins` table: one soft card a sign-in, the newest first, with whose it is (on One
  server's Sign-ins tab) or which server it is at (on One person's Agent access tab, the table
  kept to a person), since when, when it was last used, its site for a master on All sites, and
  **End the sign-in**.

  End the sign-in asks the page first. On One server it is the page's `hub_ask_end_sign_in`; on
  One person, kept to a person, the Agent access part's own press
  (`part_automation.person.agent_access` with `do: "ask_end"`), which
  `MishkaAutomationWeb.Hub.Actions.person_access/2` answers.

  ## Test ids

  `hub-sign-in-row` (with `data-id`), `hub-sign-in-skeleton`, `hub-sign-in-empty`, and in each row
  `hub-sign-in-who`, `hub-sign-in-when`, `hub-sign-in-site`, `hub-sign-in-end`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared
  alias Phoenix.LiveView.JS

  @person_part "automation.person.agent_access"

  @impl true
  def name, do: :hub_sign_in_rows

  @impl true
  def label, do: gettext("Sign-ins")

  @impl true
  def icon, do: "hero-lock-closed"

  @impl true
  def description, do: gettext("One card a person signed in at an outside server")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:person?, Map.has_key?(state.fixed_filters || %{}, :person))

    ~H"""
    <div id={@static.id} data-testid="hub-sign-in-table">
      <div :if={@loading?} class="mk-late flex flex-col gap-2" data-testid="hub-sign-in-skeleton">
        <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
      </div>

      <div :if={@failed?}>{render_error(assigns)}</div>

      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-2", @loading? && "mk-stale"]}
        data-testid="hub-sign-in-rows"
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
        class="rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center"
        data-testid="hub-sign-in-empty"
      >
        <div class={["text-[14px] font-semibold text-[#17161a]", Components.space_font()]}>
          {(@person? && gettext("Not signed in at any outside server")) ||
            gettext("Nobody is signed in")}
        </div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {(@person? &&
              gettext(
                "A server where each person signs in shows here after they sign in there the first time."
              )) ||
            gettext("Its tools show for a person after they sign in, the first time they use one.")}
        </div>
      </div>

      <div :if={@state.has_more?} class="flex justify-center pt-3">
        <Helpers.load_more
          static={@static}
          state={@state}
          myself={@myself}
          label={gettext("Show more sign-ins")}
          class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-xs font-bold text-[#3a382f]"
        />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    sign_in = assigns.record
    person? = Map.has_key?(assigns.state.fixed_filters || %{}, :person)

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(sign_in))
      |> assign(:title, (person? && server_name(sign_in)) || Cells.who(sign_in))
      |> assign(:ending, end_press(person?, sign_in))
      |> assign(:site, MishkaAutomationWeb.Helpers.site_name(sign_in))

    ~H"""
    <div
      id={@id}
      role="row"
      data-testid="hub-sign-in-row"
      data-id={@record.id}
      class={[
        "mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[9px]",
        @new? && "mk-new"
      ]}
    >
      <span class="flex h-[30px] w-[30px] flex-none items-center justify-center rounded-[9px] bg-[#f2f1fc] text-[#4f4bcc]">
        <Components.glyph name="lock" size={15} />
      </span>
      <span class="min-w-0 flex-auto">
        <span
          class="block truncate text-[12.5px] font-bold text-[#17161a]"
          data-testid="hub-sign-in-who"
        >
          {@title}
        </span>
        <span
          class="block truncate text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="hub-sign-in-when"
        >
          {since_text(@record)}
        </span>
      </span>
      <Components.site_label :if={@site} name={@site} testid="hub-sign-in-site" />
      <Components.action_button
        variant={:danger}
        icon="lock"
        phx-click={@ending}
        class="h-8 flex-none px-3 text-xs"
        data-testid="hub-sign-in-end"
      >
        {gettext("End the sign-in")}
      </Components.action_button>
    </div>
    """
  end

  defp end_press(true, sign_in),
    do: JS.push("part_" <> @person_part, value: %{do: "ask_end", id: sign_in.id})

  defp end_press(false, sign_in), do: JS.push("hub_ask_end_sign_in", value: %{id: sign_in.id})

  defp server_name(%{server: %{name: name}}) when is_binary(name), do: name
  defp server_name(_sign_in), do: gettext("an outside server")

  defp since_text(%{inserted_at: %DateTime{} = since} = sign_in) do
    used =
      case sign_in.last_used_at do
        %DateTime{} = at -> gettext("used {$ago}", ago: WorkflowParts.ago(at))
        nil -> gettext("not used yet")
      end

    gettext("signed in {$ago}", ago: WorkflowParts.ago(since)) <> " · " <> used
  end

  defp since_text(_sign_in), do: ""

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-2" data-testid="hub-sign-in-skeleton">
      <span :for={_ <- 1..2} class="mk-skel h-[50px] rounded-xl"></span>
    </div>
    """
  end
end
