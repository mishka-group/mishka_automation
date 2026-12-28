# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Plugins do
  @moduledoc """
  The Plugins part of the Settings page (#31): the plugins Automation is built from, two to a
  line, each with its package, what it adds, the events it uses, who uses it and its switch for
  the site; All / On / Off. A name opens its page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin`).

  The plugins are `MishkaAutomation.Settings.Installed.list/1`'s: Automation's own (the engine, its
  Autonomy levels and Budget), then every package the installer holds a hook of on Automation's events;
  a plugin that is not installed is not listed. Turning one off asks first, with a reason when
  workflows use it, and then keeps it off for the site
  (`MishkaAutomation.Settings.Installed.set/5`): its hooks are skipped on the site's runs from the
  next step. Undo is in the toast; turning it on asks nothing. The engine and the levels are always on, and a
  plugin the installer stopped has no switch here. A band says which plugins are off while
  workflows use them. On All sites the switches set every site's.

  A switch made elsewhere, a plugin the installer starts or stops, and a workflow that starts or
  stops using one draw the list again (`{:settings_moved, kinds}` with `:plugins` or `:workflows`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Toast

  @impl true
  def mount(socket), do: {:ok, assign(socket, filter: "all", plugins: nil)}

  @impl true
  def update(%{heard: {:settings_changed, "automation.plugins." <> _key}}, socket),
    do: {:ok, fresh(socket)}

  def update(%{heard: {:settings_moved, kinds}}, socket) do
    case Enum.any?([:plugins, :workflows], &(&1 in kinds)) do
      true -> {:ok, fresh(socket)}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: {:toast_undo, {:plugin_on, id}}}, socket),
    do: {:ok, switch(socket, id, true)}

  def update(%{heard: {:plugin_off, id, reason}}, socket),
    do: {:ok, switch(socket, id, false, reason)}

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :plugins, &fresh/1)}

  defp fresh(socket) do
    site_id = socket.assigns.context[:site_id]
    workflows = workflow_count(site_id)

    plugins =
      for plugin <- Installed.list(site_id) do
        Map.merge(plugin, %{
          on?: Installed.on?(plugin, site_id),
          used_text: used(plugin, workflows)
        })
      end

    assign(socket, plugins: plugins, workflows: workflows)
  end

  @doc "How many workflows `site_id` keeps (every site's on All sites), for the plugins every workflow uses (`MishkaAutomation.Settings.Installed.workflow_count/1`)."
  @spec workflow_count(String.t() | nil) :: non_neg_integer()
  def workflow_count(site_id), do: Installed.workflow_count(site_id)

  @doc "Who uses a plugin, in words: every workflow, a number of them, or nothing yet."
  @spec used(map(), non_neg_integer()) :: String.t()
  def used(%{used: :all}, workflows),
    do: gettext("all {$count} workflows", count: Localized.number(workflows))

  def used(%{used: 0}, _workflows), do: gettext("no workflow yet")
  def used(%{used: nil}, _workflows), do: gettext("no workflow yet")

  def used(%{used: count}, _workflows),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: Localized.number(count),
        count: count
      )

  @impl true
  def handle_event("filter", %{"option" => value}, socket) when value in ~w(all on off),
    do: {:noreply, assign(socket, :filter, value)}

  def handle_event("flip", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.plugins, &(&1.id == id)) do
      %{core?: true} ->
        Toast.send_toast(:info, gettext("The engine is always on."))
        {:noreply, socket}

      %{installer_off?: true} ->
        Toast.send_toast(
          :info,
          gettext("The installer stopped this plugin for every site. Turn it on there first.")
        )

        {:noreply, socket}

      %{on?: false} ->
        {:noreply, switch(socket, id, true)}

      %{on?: true} = plugin ->
        ask_off(socket, plugin)
        {:noreply, socket}

      nil ->
        {:noreply, socket}
    end
  end

  defp ask_off(socket, plugin) do
    %{context: context, workflows: workflows} = socket.assigns

    confirm = [
      title: off_title(context.site_id, plugin),
      body: off_text(context.site_id, plugin),
      tone: if(plugin.used == 0, do: :warn, else: :danger),
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel"),
      reason: off_reason(used_count(plugin, workflows) > 0)
    ]

    send(self(), {:settings_ask, confirm, "plugin_off", %{"id" => plugin.id}})
  end

  @doc "How many of `workflows` use `plugin`."
  @spec used_count(map(), non_neg_integer()) :: non_neg_integer()
  def used_count(%{used: :all}, workflows), do: workflows
  def used_count(%{used: count}, _workflows), do: count || 0

  @doc "The reason field of the question that turns `plugin` off (`MishkaCmsCoreWeb.Live.Admin.Ask`): needed when workflows use it, as `MishkaAutomation.Settings.Installed.set/5` asks."
  @spec off_reason(boolean()) :: keyword()
  def off_reason(needed?) do
    [
      label: gettext("Why (shown to the others)"),
      placeholder: gettext("We do not use this part"),
      required: needed?
    ]
  end

  @doc "What a page says when turning a plugin on or off was not taken."
  @spec refused(term()) :: String.t()
  def refused(:reason), do: gettext("Please say why, in a few words.")
  def refused(_error), do: gettext("You may not change the plugins of this site.")

  defp off_title(nil, plugin),
    do: gettext("Turn off \"{$plugin}\" for every site?", plugin: plugin.title)

  defp off_title(_site_id, plugin),
    do: gettext("Turn off \"{$plugin}\" for this site?", plugin: plugin.title)

  defp off_toast(nil, plugin),
    do: gettext("\"{$plugin}\" is off for every site.", plugin: plugin.title)

  defp off_toast(_site_id, plugin),
    do: gettext("\"{$plugin}\" is off for this site.", plugin: plugin.title)

  defp on_toast(nil, plugin),
    do: gettext("\"{$plugin}\" is on for every site.", plugin: plugin.title)

  defp on_toast(_site_id, plugin),
    do: gettext("\"{$plugin}\" is on for this site.", plugin: plugin.title)

  defp off_text(nil, %{off_ask: text}),
    do: text <> " " <> gettext("A site that set its own keeps its own.")

  defp off_text(_site_id, %{off_ask: text}),
    do: text <> " " <> gettext("The other sites are not touched.")

  defp off_text(nil, %{used: 0}),
    do: gettext("Nothing uses it yet. Nothing is deleted. A site that set its own keeps its own.")

  defp off_text(nil, plugin),
    do:
      gettext(
        "{$used} use what it adds, on every site. They show \"missing step type\" and cannot be published until it is back on. Runs that are going now finish. Nothing is deleted. A site that set its own keeps its own.",
        used: String.capitalize(plugin.used_text)
      )

  defp off_text(_site_id, %{used: 0}),
    do: gettext("Nothing uses it yet. Nothing is deleted, and the other sites are not touched.")

  defp off_text(_site_id, plugin),
    do:
      gettext(
        "{$used} use what it adds. They show \"missing step type\" and cannot be published until it is back on. Runs that are going now finish. Nothing is deleted, and the other sites are not touched.",
        used: String.capitalize(plugin.used_text)
      )

  defp switch(socket, id, on?, reason \\ nil) do
    %{context: context, plugins: plugins} = socket.assigns
    plugin = Enum.find(plugins, &(&1.id == id))

    case Installed.set(context.actor, context.site_id, id, on?, reason) do
      {:ok, _off} when on? ->
        send(self(), {:settings_forget, &(&1 == {:plugin_on, id})})
        Toast.send_toast(:ok, on_toast(context.site_id, plugin))
        fresh(socket)

      {:ok, _off} ->
        Toast.send_toast(:warn, off_toast(context.site_id, plugin), undo: {:plugin_on, id})
        fresh(socket)

      {:error, error} ->
        Toast.send_toast(:error, refused(error))
        socket
    end
  end

  @impl true
  def render(assigns) do
    plugins = assigns.plugins
    on = Enum.count(plugins, & &1.on?)
    off = Enum.reject(plugins, &(&1.on? or &1.used == 0 or &1[:off_text]))

    assigns =
      assign(assigns,
        shown: shown(plugins, assigns.filter),
        on: on,
        total: length(plugins),
        missing: off
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Plugins")}
        sub={sub_text(@context[:site_id])}
        testid="settings-plugins"
      >
        <:tools>
          <Components.segmented
            options={[
              %{value: "all", label: gettext("All"), count: @total},
              %{value: "on", label: gettext("On"), count: @on},
              %{value: "off", label: gettext("Off"), count: @total - @on}
            ]}
            value={@filter}
            event="filter"
            target={@myself}
            label={gettext("Show the plugins")}
            testid="settings-plugins-filter"
          />
          <Components.chip testid="settings-plugins-count">
            {gettext("{$on} of {$total} on", on: @on, total: @total)}
          </Components.chip>
        </:tools>

        <div
          :if={@missing != [] and @filter != "on"}
          class="mk-in mt-3 flex items-start gap-2.5 rounded-xl border border-[#f0dfb8] bg-[#fffaf0] px-[13px] py-2.5 text-[12.5px] font-semibold text-[#8a5a00]"
          data-testid="settings-plugins-missing"
        >
          <Components.glyph name="warn" size={15} class="mt-0.5 flex-none" />
          <span>
            {gettext(
              "Off: {$names}. Workflows that use their steps show \"missing step type\" and cannot be published until the plugin is back on. Nothing crashes.",
              names: Enum.map_join(@missing, ", ", & &1.title)
            )}
          </span>
        </div>

        <div class="@container">
          <div class="mt-[13px] grid grid-cols-1 gap-2.5 @2xl:grid-cols-2">
            <div
              :for={plugin <- @shown}
              class={[
                "flex items-start gap-[11px] rounded-[13px] border border-[#ecebe6] px-[13px] py-3",
                (plugin.on? && "bg-white") || "bg-[#faf9f6]"
              ]}
              data-testid={"settings-plugin-" <> plugin.id}
            >
              <Frame.tile
                tone={(plugin.on? && plugin.tone) || :off}
                icon={plugin.icon}
                size={34}
                radius="rounded-[10px]"
                class={!plugin.on? && "text-[#a8a5a0]!"}
              />
              <div class="min-w-0 flex-auto">
                <div class="flex items-baseline gap-[7px]">
                  <.link
                    navigate={Routes.plugin_path(plugin.id)}
                    class={[
                      "text-[13px] font-bold no-underline",
                      (plugin.on? && "text-[#17161a]") || "text-[#6f6d68]"
                    ]}
                    data-testid="settings-plugin-name"
                  >
                    {plugin.title}
                  </.link>
                  <span
                    :if={version(plugin) != ""}
                    class={["text-[10px] text-[#5c5a54]", Components.mono_font()]}
                  >
                    {version(plugin)}
                  </span>
                </div>
                <div class={[
                  "truncate text-[10.5px] text-[#6f6d68]",
                  Components.mono_font()
                ]}>
                  {plugin.id}
                </div>
                <div
                  :if={plugin[:about]}
                  class="mt-[5px] text-[11.5px] font-medium text-[#3a382f] [overflow-wrap:anywhere]"
                  data-testid="settings-plugin-about"
                >
                  {plugin.about}
                </div>
                <div class="mt-[5px] text-[11.5px] font-medium text-[#6f6d68]">
                  {(!plugin.on? && plugin[:off_text]) || plugin.adds}
                </div>
                <div class="mt-[7px] flex flex-wrap items-center gap-1">
                  <span
                    :for={event <- plugin.events}
                    class={[
                      "inline-flex items-center whitespace-nowrap rounded-[7px] border border-[#ecebe6] bg-white px-[7px] py-0.5 text-[10px] font-semibold text-[#3a382f]",
                      Components.mono_font()
                    ]}
                  >
                    {event}
                  </span>
                  <span class="ml-auto whitespace-nowrap text-[10.5px] font-medium text-[#6f6d68]">
                    {plugin.used_text}
                  </span>
                </div>
              </div>
              <Frame.switch
                :if={!plugin.core?}
                on={plugin.on?}
                label={flip_label(plugin)}
                phx-click="flip"
                phx-value-id={plugin.id}
                phx-target={@myself}
                data-testid={"settings-plugin-" <> plugin.id <> "-switch"}
              />
              <Components.chip :if={plugin.core?} class="flex-none">
                {gettext("always on")}
              </Components.chip>
            </div>
          </div>
        </div>

        <div
          :if={@shown == []}
          class="flex flex-col items-center gap-1.5 px-5 py-[26px] text-center"
          data-testid="settings-plugins-empty"
        >
          <div class="text-sm font-bold text-[#17161a]">{empty_title(@filter)}</div>
          <div class="text-xs font-medium text-[#6f6d68]">{empty_text(@filter)}</div>
        </div>
      </Frame.part>
    </div>
    """
  end

  defp shown(plugins, "on"), do: Enum.filter(plugins, & &1.on?)
  defp shown(plugins, "off"), do: Enum.reject(plugins, & &1.on?)
  defp shown(plugins, _all), do: plugins

  @doc "A plugin's version: `core` for the engine, else the package's; empty when it has none."
  @spec version(map()) :: String.t()
  def version(%{core?: true}), do: gettext("core")
  def version(%{version: version}) when is_binary(version), do: version
  def version(_plugin), do: ""

  defp flip_label(%{on?: true, title: title}), do: gettext("Turn off {$plugin}", plugin: title)
  defp flip_label(%{title: title}), do: gettext("Turn on {$plugin}", plugin: title)

  defp empty_title("off"), do: gettext("No plugin is off")
  defp empty_title(_on), do: gettext("No plugin is on")

  defp sub_text(nil),
    do:
      gettext(
        "Automation is built from installer plugins. Each adds step types, triggers or checks through events. Here each is switched for every site; a site that sets its own keeps its own. Press a name to open it."
      )

  defp sub_text(_site_id),
    do:
      gettext(
        "Automation is built from installer plugins. Each adds step types, triggers or checks through events, and each can be switched off for this site. Press a name to open it."
      )

  defp empty_text("off"), do: gettext("Every part of Automation is on here.")
  defp empty_text(_on), do: gettext("Turn a plugin on to use what it adds.")
end
