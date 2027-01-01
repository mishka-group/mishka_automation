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
      chosen part is in the address (`?section=`); an unknown one opens the first. Each part is
      drawn with an id of its own (`settings-section-<key>`), so a switch swaps the component
      rather than patching one part's element into another's. On a phone the menu is a sticky
      strip at the top that scrolls sideways, as the CMS settings' is.
    * **Settings for** picks the site with the core's pick (`MishkaCmsCore.Accounts.AdminSite`), so
      the top bar and every other admin page follow it; a master picks it in a combobox that
      searches the sites (`MishkaAutomation.Settings.SiteForm`), a site admin sees only their own
      site.
    * **Automation is on** switches the site's Automation off, with a reason the others read
      (`MishkaAutomation.Settings.Switch`): a rose band says so, with who and why, and "Turn it on again";
      the toast has Undo. On All sites there is no switch: it is one site's.

  The head's buttons open People and roles (`MishkaAutomationWeb.Routes.people_path/0`) and Levels
  and budgets (the Trust page, `MishkaAutomationWeb.Routes.trust_path/0`), as the design's board
  draws them. The menu's numbers are read once after the page connects, each a skeleton until
  then, and again when a setting of the site changes, never on each draw; when they cannot be read
  the menu says so with **Try again** (`MishkaAutomationWeb.PageRead`), and the sections still
  open.

  A part draws its own windows and asks the page to open and close them
  (`{:settings_window, :open | :close, id}`, `MishkaCmsCoreWeb.Live.Admin.Windows`), so closing one
  whose form holds changes asks first.

  A part's gervaz table follows its own topics (its `realtime`), and the page hands their broadcasts
  to it (`MishkaGervaz.Table.Realtime.attach/1`), so the part never forwards a row itself.

  It follows the site's settings live (the core's `setting:<site>:updated`, `setting:updated` on
  All sites): a switch turned elsewhere shows at once, and a saved limit reaches the part, which
  says so instead of overwriting what is being typed. It follows what the parts draw beyond the
  settings too (`MishkaAutomation.Topics`): the roles in the site's projects and who holds its CMS
  permissions, its connections and its workflows. A burst of those counts the menu's numbers again
  once (`MishkaCmsCoreWeb.Live.Admin.LivePage.soon/2`) and tells the shown part what moved
  (`heard: {:settings_moved, kinds}`, a set of `:members`, `:people`, `:connections`,
  `:channels`, `:workflows`, `:models`, `:keys`, `:bots` and `:plugins`), which reads its own part again: Who may use it its people, Chat channels its
  connections, Triggers its kind tiles, Models and providers its providers and jobs, Plugins its
  list, Pipeline its hooks. `:plugins` is the installer's: a hook of one of Automation's events
  started or stopped (mishka_installer's `:purge_create` of the event). The gervaz tables of the
  parts follow their own rows.

  `/admin/dashboard/automation/settings/connections`, the address above a connection's own page,
  sends the person here, to the Connections part.
  """

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`.
  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(MishkaAutomationWeb.SecretPage)

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.settings")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  require Ash.Query

  alias MishkaAutomation.Settings.SiteLimits

  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, PageRead, Routes, UIAdapter, Undo}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.settings_page()
  @path "/admin/dashboard/automation/settings"

  @impl true
  def mount(_params, _session, %{assigns: %{live_action: :connections}} = socket),
    do: {:ok, redirect(socket, to: Routes.settings_path("connections"))}

  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    site_id = user.site_id

    if connected?(socket) do
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(site_id))
      MishkaInstaller.subscribe("event")

      # A site's page also hears what a master keeps for every site (the master-only lists),
      # announced once on All sites' topic, not on each site's.
      if site_id,
        do:
          Phoenix.PubSub.subscribe(
            MishkaCmsCore.PubSub,
            MishkaAutomation.Settings.Store.topics(nil) |> hd()
          )
    end

    context = %{actor: user, site_id: site_id, site_name: site_name(site_id)}

    new_socket =
      socket
      |> assign(
        page_title: gettext("Settings"),
        context: context,
        record: %{site_id: site_id, actor: user}
      )
      |> assign(master?: AdminSite.master?(user))
      |> assign(sections: PageParts.all(@page, :section, context), section: nil)
      |> assign(counts: %{})
      |> start_counts()
      |> switch_state()
      |> Ask.attach()
      |> Windows.attach(
        inline: [
          "site-limits",
          "site-jobs",
          "script-sites",
          "memory-sites",
          "hub-open-sites",
          "settings-pipeline",
          "memory-node-cap",
          "hub-open-limits",
          "knowledge-embedding",
          "knowledge-reranker",
          "knowledge-voice"
        ]
      )
      |> Leave.attach(params: ["section"])
      |> Toast.attach()
      |> assign(moved: MapSet.new())
      |> MishkaAutomationWeb.Live.tables(&topics/1, &Function.identity/1, halt: false)

    {:ok, new_socket}
  end

  # What the parts and the menu's numbers draw beyond the settings: the roles in the projects, who
  # holds the CMS permissions, the agent keys and the bots (Who may use it), the connections (their
  # number, Chat channels), the channels a site made (their number), the workflows (the trigger kinds
  # a workflow starts by, Triggers), the site's embedding spaces (Knowledge, while a model embeds),
  # its model providers and jobs, and its spend (the jobs' calls today, handed to the Models and
  # providers part as it is).
  defp topics(site_id),
    do:
      Topics.members(site_id) ++
        Topics.people(site_id) ++
        Topics.connections(site_id) ++
        Topics.channels(site_id) ++
        Topics.workflows(site_id) ++
        Topics.knowledge_spaces(site_id) ++
        Topics.models(site_id) ++
        Topics.spend(site_id) ++ Topics.hub_clients(site_id) ++ Topics.bots(site_id)

  @moved [
    {"automation:project_member:", :members},
    {"automation:people:", :people},
    {"automation:connection:", :connections},
    {"automation:channel:", :channels},
    {"automation:workflow:", :workflows},
    {"automation:model", :models},
    {"automation:hub_clients:", :keys}
  ]

  # The bots' topic tells what they do too.
  defp moved_by(%{topic: topic, event: "bot"}),
    do: if(String.ends_with?(topic, ":bots"), do: :bots)

  defp moved_by(%{topic: topic}),
    do:
      Enum.find_value(@moved, fn {prefix, kind} -> String.starts_with?(topic, prefix) && kind end)

  # Once for a burst: the menu's numbers are counted again and the shown part hears what moved.
  defp moved(%{assigns: %{moved: kinds}} = socket) do
    tell_section(socket, {:settings_moved, kinds})

    socket
    |> assign(:moved, MapSet.new())
    |> counted()
    |> PageRead.ok(:counted)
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

  defp counted(socket) do
    %{sections: sections, record: record} = socket.assigns
    assign(socket, :counts, counts(sections, record))
  end

  defp counts(sections, record), do: Map.new(sections, &{&1.key, PageParts.count(&1, record)})

  defp start_counts(socket) do
    %{sections: sections, record: record} = socket.assigns
    PageRead.start(socket, :counted, fn -> counts(sections, record) end)
  end

  @impl true
  def handle_async(:counted, {:ok, counts}, socket),
    do: {:noreply, socket |> assign(counts: counts) |> PageRead.ok(:counted)}

  def handle_async(:counted, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :counted, __MODULE__, reason)}

  defp switch_state(%{assigns: %{context: %{site_id: nil}}} = socket),
    do: assign(socket, on?: true, why: nil)

  defp switch_state(%{assigns: %{context: %{site_id: site_id, actor: actor}}} = socket),
    do: assign(socket, on?: Switch.on?(site_id), why: Switch.why(site_id, actor))

  @impl true
  def handle_params(params, _uri, socket) do
    section = PageParts.pick(socket.assigns.sections, params["section"])
    {:noreply, assign(socket, :section, section)}
  end

  @impl true
  def handle_event("read_retry", %{"key" => "counted"}, socket),
    do: {:noreply, start_counts(socket)}

  # The part that is open stays as it is, with what is typed in it.
  def handle_event("section", %{"section" => key}, %{assigns: %{section: %{key: key}}} = socket),
    do: {:noreply, push_patch(socket, to: section_path(key))}

  def handle_event("section", %{"section" => key}, socket),
    do: {:noreply, Windows.change_tab(socket, section_path(key))}

  def handle_event("switch", _params, %{assigns: %{on?: true}} = socket) do
    %{site_id: site_id, site_name: name} = socket.assigns.context

    confirm = [
      title: gettext("Switch Automation off on {$site}?", site: name),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{No trigger starts a run on this site and nobody can start one by hand. The 1 run that has begun goes on to its end, and runs that wait their turn start once it is on again. Nothing is deleted, and the other sites are not touched.}}\n* {{No trigger starts a run on this site and nobody can start one by hand. The {$count} runs that have begun go on to their end, and runs that wait their turn start once it is on again. Nothing is deleted, and the other sites are not touched.}}",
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
          |> Toast.push(:warn, gettext("Automation is off on {$site}.", site: name),
            undo: {:switch_on, site_id}
          )

        {:error, :reason} ->
          Toast.push(socket, :error, gettext("Please say why, in a few words."))

        {:error, _refused} ->
          Toast.push(socket, :error, gettext("You may not switch Automation off for this site."))
      end

    {:noreply, new_socket}
  end

  # The answer of a question a part asked for by name (`{:settings_ask, confirm, event, params}`).
  def handle_event("plugin_off", %{"id" => id, "reason" => reason}, socket) do
    tell_section(socket, {:plugin_off, id, reason})
    {:noreply, socket}
  end

  defp switch_on(socket) do
    %{actor: actor, site_id: site_id, site_name: name} = socket.assigns.context

    case Switch.on(actor, site_id) do
      :ok ->
        socket
        |> switch_state()
        |> Undo.forget(&(&1 == {:switch_on, site_id}))
        |> Toast.push(:ok, gettext("Automation is on again on {$site}.", site: name))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not switch Automation on for this site."))
    end
  end

  defp going(site_id) do
    MishkaAutomation.Run
    |> Ash.Query.filter(state in [:queued, :running, :waiting])
    |> Ash.count!(tenant: site_id, authorize?: false)
  end

  defp keep_site(socket, chosen) do
    case AdminSite.keep(socket.assigns.current_user, chosen) do
      :ok ->
        socket
        |> put_flash(
          :info,
          gettext("These are the settings of {$site} now.", site: picked(chosen))
        )
        |> push_navigate(to: section_path(socket.assigns.section && socket.assigns.section.key))

      {:error, :refused} ->
        socket
    end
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
  def handle_info({:settings_site, chosen}, socket) do
    new_socket =
      case chosen == (socket.assigns.context.site_id || AdminSite.all()) do
        true -> socket
        false -> keep_site(socket, chosen)
      end

    {:noreply, new_socket}
  end

  def handle_info({:toast_undo, {:switch_on, _site_id}}, socket),
    do: {:noreply, switch_on(socket)}

  def handle_info({:settings_ask, confirm, fun}, socket) when is_function(fun, 1),
    do: {:noreply, Ask.ask(socket, confirm, nil, fun)}

  def handle_info({:settings_ask, confirm, event, params}, socket) when is_binary(event),
    do: {:noreply, Ask.ask(socket, confirm, nil, event, params)}

  def handle_info({:settings_forget, stale?}, socket) when is_function(stale?, 1),
    do: {:noreply, Undo.forget(socket, stale?)}

  def handle_info({:settings_window, :open, id}, socket) when is_binary(id),
    do: {:noreply, Windows.open(socket, id)}

  def handle_info({:settings_window, :open, id, :drawer}, socket) when is_binary(id),
    do: {:noreply, Windows.open(socket, id, :drawer)}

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
          socket |> switch_state() |> counted() |> PageRead.ok(:counted)

        _other ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{} = message, socket) do
    case moved_by(message) do
      nil ->
        tell_section(socket, message)
        {:noreply, socket}

      kind ->
        new_socket =
          socket
          |> update(:moved, &MapSet.put(&1, kind))
          |> LivePage.heard_row(message, %{}, &moved/1)

        {:noreply, new_socket}
    end
  end

  def handle_info(
        %{channel: "event", status: :purge_create, data: "automation:" <> _} = message,
        socket
      ) do
    new_socket =
      socket
      |> update(:moved, &MapSet.put(&1, :plugins))
      |> LivePage.heard_row(message, %{}, &moved/1)

    {:noreply, new_socket}
  end

  def handle_info(message, socket) do
    tell_section(socket, message)
    {:noreply, socket}
  end

  defp tell_section(
         %{assigns: %{section: %PageParts.Part{component: component} = section}},
         message
       )
       when component != nil,
       do: send_update(component, id: section_id(section), heard: message)

  defp tell_section(_socket, _message), do: :ok

  defp section_id(%PageParts.Part{key: key}),
    do: "settings-section-" <> String.replace(key, ".", "-")

  defp section_id(nil), do: "settings-section"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :section_id, section_id(assigns.section))

    ~H"""
    <div
      class={["flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-settings-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Settings")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings")}
        ]}
      >
        <:sub>
          <span data-testid="settings-scope">
            {(@context.site_id &&
                gettext(
                  "Everything here is for this site. Each part is a plugin, so you can switch one off and the rest keeps working."
                )) ||
              gettext(
                "Everything here is for every site, until a site sets its own. Each part is a plugin, so you can switch one off and the rest keeps working."
              )}
          </span>
        </:sub>
        <:actions>
          <Components.action_button
            icon="users"
            navigate={Routes.people_path()}
            class="h-10"
            data-testid="settings-people"
          >
            {gettext("People and roles")}
          </Components.action_button>
          <Components.action_button
            icon="shield"
            navigate={Routes.trust_path()}
            class="h-10"
            data-testid="settings-levels"
          >
            {gettext("Levels and budgets")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <section
        :if={!@on?}
        class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-[13px]"
        data-testid="settings-off-band"
        role="status"
      >
        <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbe3e8] text-[#a23a52]">
          <Components.glyph name="pause" size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Automation is off on {$site}", site: @context.site_name)}
          </div>
          <div class="mt-[3px] text-[12.5px] font-medium text-[#5c5a54]">
            {gettext(
              "No trigger starts a run and no bot wakes. Runs that had begun go on to their end, also those that wait for a person or a time. Runs that wait their turn start once it is on again. Nothing was deleted, and the other sites are not touched."
            )}
          </div>
          <div
            :if={Frame.why_line(@why)}
            class="mt-1 text-xs font-semibold text-[#7d2a3d]"
            data-testid="settings-off-why"
          >
            {Frame.why_line(@why)}
          </div>
        </div>
        <Components.action_button
          phx-click="switch"
          class="border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"
          data-testid="settings-on-again"
        >
          {gettext("Turn it on again")}
        </Components.action_button>
      </section>

      <div class="grid items-start gap-4 min-[981px]:grid-cols-[228px_minmax(0,1fr)] max-[980px]:block!">
        <div class="flex min-w-0 flex-col gap-3 max-[980px]:contents">
          <nav
            role="tablist"
            aria-label={gettext("Sections of the settings")}
            class={[
              "flex flex-col rounded-2xl border border-[#ecebe6] bg-white p-2 shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
              "max-[980px]:sticky max-[980px]:top-0 max-[980px]:z-30 max-[980px]:-mx-[15px] max-[980px]:-mt-2 max-[980px]:mb-4 max-[980px]:flex-row max-[980px]:gap-2 max-[980px]:overflow-x-auto max-[980px]:overflow-y-hidden max-[980px]:rounded-none max-[980px]:border-0 max-[980px]:border-b max-[980px]:border-[#e6e4de] max-[980px]:bg-[#f6f5f2] max-[980px]:px-[15px] max-[980px]:py-2.5 max-[980px]:shadow-none max-[980px]:[scrollbar-width:none] max-[980px]:[&::-webkit-scrollbar]:hidden"
            ]}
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
                "flex h-[38px] w-full flex-none cursor-pointer items-center gap-[9px] whitespace-nowrap rounded-[10px] border-0 px-2.5 text-left text-[12.5px] font-bold",
                "max-[980px]:h-auto max-[980px]:w-auto max-[980px]:gap-[13px] max-[980px]:rounded-xl max-[980px]:border max-[980px]:border-solid max-[980px]:px-[14px] max-[980px]:py-2.5 max-[980px]:text-[13.5px]",
                (@section && @section.key == part.key &&
                   "bg-[#f2f1fc] text-[#4f4bcc] max-[980px]:border-[#dcdbf5] max-[980px]:shadow-[0_6px_18px_rgba(79,75,204,0.12)]") ||
                  "bg-transparent text-[#3a382f] hover:bg-[#f6f5f1] max-[980px]:border-[#ecebe6] max-[980px]:bg-white max-[980px]:shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
              ]}
              data-testid={"settings-menu-" <> part.key}
            >
              <span
                :if={part.icon}
                class={[
                  "min-[981px]:contents max-[980px]:flex max-[980px]:size-10 max-[980px]:shrink-0 max-[980px]:items-center max-[980px]:justify-center max-[980px]:rounded-xl",
                  (@section && @section.key == part.key && "max-[980px]:bg-[#e4e2f7]") ||
                    "max-[980px]:bg-[#f5f4f0] max-[980px]:text-[#8a877f]"
                ]}
              >
                <Components.glyph name={part.icon} size={15} />
              </span>
              <span class="flex-auto">{SiteLimits.text(part.label)}</span>
              <span
                :if={@counted.loading && part.count != nil}
                class="mk-skel inline-block h-3 w-5 rounded"
                aria-hidden="true"
                data-testid={"settings-menu-" <> part.key <> "-count-loading"}
              ></span>
              <span
                :if={@counts[part.key] != nil}
                class={[
                  "text-[10.5px]",
                  Components.mono_font(),
                  (@section && @section.key == part.key && "text-[#4f4bcc]") || "text-[#6f6d68]"
                ]}
                data-testid={"settings-menu-" <> part.key <> "-count"}
              >
                {(is_integer(@counts[part.key]) && Localized.number(@counts[part.key])) ||
                  @counts[part.key]}
              </span>
            </button>
            <div
              :if={@counted.failed}
              role="alert"
              class="flex flex-wrap items-center gap-2 px-2.5 py-2 text-[11.5px] font-medium text-[#a23a52]"
              data-testid="settings-counts-error"
            >
              <span class="flex-auto">{gettext("The numbers could not be read.")}</span>
              <button
                type="button"
                phx-click="read_retry"
                phx-value-key="counted"
                class="cursor-pointer rounded-lg border border-[#f0d5dc] bg-white px-2 py-1 text-[11.5px] font-bold text-[#a23a52]"
                data-testid="settings-counts-retry"
              >
                {gettext("Try again")}
              </button>
            </div>
          </nav>

          <section
            class="rounded-2xl border border-[#ecebe6] bg-white p-3.5 shadow-[0_1px_2px_rgba(30,28,24,0.04)] max-[980px]:mb-4"
            data-testid="settings-site"
          >
            <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Settings for")}</div>
            <div
              :if={@master?}
              class={[
                "relative mt-1.5 [&_label]:sr-only [&_[data-role=gervaz-search-clear]]:hidden",
                "[&_input[role=combobox]]:h-[42px] [&_input[role=combobox]]:rounded-[11px] [&_input[role=combobox]]:border-[#ecebe6] [&_input[role=combobox]]:px-2.5 [&_input[role=combobox]]:text-[12.5px] [&_input[role=combobox]]:font-bold [&_input[role=combobox]]:text-[#3a382f]"
              ]}
              data-testid="settings-site-picker"
            >
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id="settings-site-form"
                resource={MishkaAutomation.Settings.SiteForm}
                current_user={@current_user}
                submit={:external}
                defaults={%{site_id: @context.site_id}}
              />
            </div>
            <div
              :if={!@master?}
              class="mt-1.5 flex h-[42px] items-center rounded-[11px] border border-[#ecebe6] bg-white px-2.5 text-[12.5px] font-bold text-[#3a382f]"
              data-testid="settings-site-name"
            >
              <span class="truncate">{@context.site_name}</span>
            </div>

            <button
              :if={@context.site_id}
              type="button"
              role="switch"
              aria-checked={to_string(@on?)}
              phx-click="switch"
              class="mt-3 flex w-full cursor-pointer items-center gap-2.5 border-0 bg-transparent p-0 text-left"
              data-testid="settings-switch"
            >
              <span class={[
                "relative h-[22px] w-[38px] flex-none rounded-[11px] transition-colors",
                (@on? && "bg-[#1f9d6b]") || "bg-[#d6d4cd]"
              ]}>
                <span class={[
                  "absolute top-[3px] h-4 w-4 rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,0.2)] transition-[left]",
                  (@on? && "left-[19px]") || "left-[3px]"
                ]}></span>
              </span>
              <span class="text-xs font-bold text-[#17161a]">
                {(@on? && gettext("Automation is on")) || gettext("Automation is off")}
              </span>
            </button>
            <p :if={@context.site_id} class="mt-[7px] mb-0 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext("Switch it off for this site and the other sites are not touched.")}
            </p>
            <p
              :if={!@context.site_id}
              class="mt-[7px] mb-0 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="settings-all-sites"
            >
              {gettext(
                "These are every site's settings. Pick a site to set its own and to switch its Automation off."
              )}
            </p>
          </section>
        </div>

        <div class="flex min-w-0 flex-col gap-4">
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

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end
end
