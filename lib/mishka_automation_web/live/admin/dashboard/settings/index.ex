# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index do
  @moduledoc """
  The Settings page (#31) at `/admin/dashboard/automation/settings`: Automation's settings of one
  site, each part a plugin.

    * **The parts** are the parts of `automation.settings`'s `:section` slot
      (`MishkaCmsCoreWeb.Live.Admin.PageParts`, see `MishkaAutomationWeb.Settings.Parts`): only the
      registered ones are in the side menu, each with its count, and the chosen one is drawn. The
      chosen part is in the address (`?section=`); an unknown one opens the first.
    * **Settings for** picks the site with the core's pick (`MishkaCmsCore.Accounts.AdminSite`), so
      the top bar and every other admin page follow it; a site admin sees only their own site.
    * **Automation is on** switches the site's Automation off, with a reason the others read
      (`MishkaAutomation.Switch`): a rose band says so, with who and why, and "Turn it on again";
      the toast has Undo. On All sites there is no switch: it is one site's.

  A part draws its own windows and asks the page to open and close them
  (`{:settings_window, :open | :close, id}`, `MishkaCmsCoreWeb.Live.Admin.Windows`), so closing one
  whose form holds changes asks first.

  It follows the site's settings live (the core's `setting:<site>:updated`, `setting:updated` on
  All sites): a switch turned elsewhere shows at once, and a saved limit reaches the part, which
  says so instead of overwriting what is being typed.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.settings")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.{SiteLimits, Switch}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, PageParts, Windows}
  alias MishkaGervaz.Toast

  @page "automation.settings"
  @path "/admin/dashboard/automation/settings"
  @section_id "settings-section"

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    site_id = user.site_id

    if connected?(socket),
      do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(site_id))

    context = %{actor: user, site_id: site_id, site_name: site_name(site_id)}

    new_socket =
      socket
      |> assign(page_title: gettext("Settings"), context: context, record: %{site_id: site_id})
      |> assign(master?: AdminSite.master?(user), sites: sites(user))
      |> assign(sections: PageParts.all(@page, :section, context), section: nil)
      |> switch_state()
      |> Ask.attach()
      |> Windows.attach(outside: ["site-limits"])
      |> Toast.attach()

    {:ok, new_socket}
  end

  defp topic(nil), do: "setting:updated"
  defp topic(site_id), do: "setting:#{site_id}:updated"

  defp site_name(nil), do: gettext("every site")

  defp site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      {:error, :not_found} -> gettext("this site")
    end
  end

  defp sites(user) do
    case AdminSite.master?(user) do
      true ->
        SiteState.get_active_sites()
        |> Enum.map(&%{id: &1.id, name: &1.name})
        |> Enum.sort_by(&String.downcase(&1.name))

      false ->
        []
    end
  end

  defp switch_state(%{assigns: %{context: %{site_id: nil}}} = socket),
    do: assign(socket, on?: true, why: nil)

  defp switch_state(%{assigns: %{context: %{site_id: site_id}}} = socket),
    do: assign(socket, on?: Switch.on?(site_id), why: Switch.why(site_id))

  @impl true
  def handle_params(params, _uri, socket) do
    section = PageParts.pick(socket.assigns.sections, params["section"])
    {:noreply, assign(socket, :section, section)}
  end

  @impl true
  def handle_event("section", %{"section" => key}, socket),
    do: {:noreply, push_patch(socket, to: section_path(key))}

  def handle_event("site", %{"site" => chosen}, socket) do
    new_socket =
      case AdminSite.keep(socket.assigns.current_user, chosen) do
        :ok ->
          socket
          |> put_flash(
            :info,
            gettext("These are the settings of %{site} now.", site: picked(chosen))
          )
          |> push_navigate(to: section_path(socket.assigns.section && socket.assigns.section.key))

        {:error, :refused} ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("switch", _params, %{assigns: %{on?: true}} = socket) do
    %{site_id: site_id, site_name: name} = socket.assigns.context

    confirm = [
      title: gettext("Switch Automation off on %{site}?", site: name),
      body:
        gettext(
          "No trigger starts a run on this site and nobody can start one by hand. The %{count} runs that are going now finish. Nothing is deleted, and the other sites are not touched.",
          count: going(site_id)
        ),
      tone: :danger,
      confirm_label: gettext("Switch it off"),
      cancel_label: gettext("Cancel"),
      reason: [
        label: gettext("Why (shown to the others)"),
        placeholder: gettext("We move the site to a new server tonight"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_switch_off")}
  end

  def handle_event("switch", _params, socket), do: {:noreply, switch_on(socket)}

  def handle_event("do_switch_off", %{"reason" => reason}, socket) do
    %{actor: actor, site_id: site_id, site_name: name} = socket.assigns.context

    new_socket =
      case Switch.off(actor, site_id, reason) do
        {:ok, _why} ->
          socket
          |> switch_state()
          |> Toast.push(:warn, gettext("Automation is off on %{site}.", site: name),
            undo: {:switch_on, site_id}
          )

        {:error, :reason} ->
          Toast.push(socket, :error, gettext("Please say why, in a few words."))

        {:error, _refused} ->
          Toast.push(socket, :error, gettext("You may not switch Automation off on this site."))
      end

    {:noreply, new_socket}
  end

  defp switch_on(socket) do
    %{actor: actor, site_id: site_id, site_name: name} = socket.assigns.context

    case Switch.on(actor, site_id) do
      :ok ->
        socket
        |> switch_state()
        |> Toast.push(:ok, gettext("Automation is on again on %{site}.", site: name))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not switch Automation on on this site."))
    end
  end

  defp going(site_id) do
    MishkaAutomation.Run
    |> Ash.Query.filter(state in [:queued, :running, :waiting])
    |> Ash.count!(tenant: site_id, authorize?: false)
  end

  defp picked(chosen) do
    case AdminSite.all() do
      ^chosen -> gettext("every site")
      _site -> site_name(chosen)
    end
  end

  defp section_path(nil), do: @path
  defp section_path(key), do: "#{@path}?section=#{key}"

  @impl true
  def handle_info({:toast_undo, {:switch_on, _site_id}}, socket),
    do: {:noreply, switch_on(socket)}

  def handle_info({:settings_ask, confirm, fun}, socket) when is_function(fun, 1),
    do: {:noreply, Ask.ask(socket, confirm, nil, fun)}

  def handle_info({:settings_window, :open, id}, socket) when is_binary(id),
    do: {:noreply, Windows.open(socket, id)}

  def handle_info({:settings_window, :close, id}, socket) when is_binary(id),
    do: {:noreply, Windows.close(socket, id)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "setting:" <> _, payload: %{data: %{key: key}}},
        socket
      ) do
    new_socket =
      case key do
        "automation." <> _rest ->
          tell_section(socket, {:settings_changed, key})
          switch_state(socket)

        _other ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_info(message, socket) do
    tell_section(socket, message)
    {:noreply, socket}
  end

  defp tell_section(%{assigns: %{section: %PageParts.Part{component: component}}}, message)
       when component != nil,
       do: send_update(component, id: @section_id, heard: message)

  defp tell_section(_socket, _message), do: :ok

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :section_id, @section_id)

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-settings-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />

      <Components.page_head
        title={gettext("Settings")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings")}
        ]}
      >
        <:sub>
          {gettext(
            "Everything here is for one site. Each part is a plugin, so you can switch one off and the rest keeps working."
          )}
        </:sub>
      </Components.page_head>

      <section
        :if={!@on?}
        class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-[13px]"
        data-testid="settings-off-band"
        role="status"
      >
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-white text-[#a23a52]">
          <Components.glyph name="pause" size={16} />
        </span>
        <div class="min-w-0 flex-[1_1_320px]">
          <div class="text-[13.5px] font-bold text-[#7d2a3d]">
            {gettext("Automation is off on %{site}", site: @context.site_name)}
          </div>
          <div class="text-[12.5px] font-medium text-[#a23a52]">
            {gettext(
              "No trigger starts a run. Runs that were going finish. Nothing was deleted, and the other sites are not touched."
            )}
          </div>
          <div
            :if={why_line(@why)}
            class="mt-1 text-xs font-semibold text-[#7d2a3d]"
            data-testid="settings-off-why"
          >
            {why_line(@why)}
          </div>
        </div>
        <Components.action_button
          variant={:secondary}
          phx-click="switch"
          data-testid="settings-on-again"
        >
          {gettext("Turn it on again")}
        </Components.action_button>
      </section>

      <div class="grid gap-4 md:grid-cols-[220px_minmax(0,1fr)]">
        <nav
          role="tablist"
          aria-label={gettext("Sections of the settings")}
          class="flex gap-1 overflow-x-auto md:flex-col"
          data-testid="settings-menu"
        >
          <button
            :for={part <- @sections}
            type="button"
            role="tab"
            aria-selected={to_string(@section != nil and @section.key == part.key)}
            phx-click="section"
            phx-value-section={part.key}
            class={[
              "flex flex-none items-center gap-2.5 rounded-[10px] px-3 py-2 text-left text-[13px] font-bold",
              (@section && @section.key == part.key && "bg-[#f2f1fc] text-[#4f4bcc]") ||
                "text-[#3a382f] hover:bg-[#f6f5f1]"
            ]}
            data-testid={"settings-menu-" <> part.key}
          >
            <Components.glyph :if={part.icon} name={part.icon} size={15} />
            <span class="flex-1">{SiteLimits.text(part.label)}</span>
            <span
              :if={count = PageParts.count(part, @record)}
              class="text-[11.5px] font-bold opacity-70"
              data-testid={"settings-menu-" <> part.key <> "-count"}
            >
              {count}
            </span>
          </button>
        </nav>

        <div class="flex min-w-0 flex-col gap-4">
          <Components.card testid="settings-site">
            <div class="flex flex-wrap items-center gap-3">
              <span class="text-xs font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
                {gettext("Settings for")}
              </span>
              <form :if={@master?} phx-change="site" id="settings-site-form">
                <select
                  name="site"
                  aria-label={gettext("Site")}
                  class="mk-in h-9 rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[13px] font-semibold"
                  data-testid="settings-site-select"
                >
                  <option value={AdminSite.all()} selected={is_nil(@context.site_id)}>
                    {gettext("All sites")}
                  </option>
                  <option
                    :for={site <- @sites}
                    value={site.id}
                    selected={site.id == @context.site_id}
                  >
                    {site.name}
                  </option>
                </select>
              </form>
              <span :if={!@master?} class="text-[13px] font-semibold text-[#17161a]">
                {@context.site_name}
              </span>

              <button
                :if={@context.site_id}
                type="button"
                role="switch"
                aria-checked={to_string(@on?)}
                phx-click="switch"
                class="ml-auto flex items-center gap-2 text-[13px] font-bold text-[#17161a]"
                data-testid="settings-switch"
              >
                <span class={[
                  "relative h-[22px] w-[40px] rounded-full transition-colors",
                  (@on? && "bg-[#1f9d6b]") || "bg-[#d6d4cd]"
                ]}>
                  <span class={[
                    "absolute top-[3px] h-4 w-4 rounded-full bg-white shadow transition-all",
                    (@on? && "left-[21px]") || "left-[3px]"
                  ]}></span>
                </span>
                {(@on? && gettext("Automation is on")) || gettext("Automation is off")}
              </button>
            </div>
            <p :if={@context.site_id} class="mt-2 mb-0 text-xs font-medium text-[#6f6d68]">
              {gettext("Switch it off for this site and the other sites are not touched.")}
            </p>
            <p :if={!@context.site_id} class="mt-2 mb-0 text-xs font-medium text-[#6f6d68]">
              {gettext("Choose one site to switch its Automation off.")}
            </p>
          </Components.card>

          <PageParts.part
            :if={@section}
            part={@section}
            id={@section_id}
            record={@record}
            context={@context}
          />

          <Components.card :if={!@section} testid="automation-settings-page-panel">
            <Components.list_state
              status={:empty}
              title={gettext("Nothing to set yet")}
              text={gettext("The parts of the settings show here, each one a plugin.")}
            />
          </Components.card>
        </div>
      </div>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp why_line(%{"reason" => reason} = why) do
    case why["by"] do
      by when by in [nil, ""] -> gettext("Why: %{reason}", reason: reason)
      by -> gettext("Switched off by %{by}: %{reason}", by: by, reason: reason)
    end
  end

  defp why_line(_why), do: nil
end
