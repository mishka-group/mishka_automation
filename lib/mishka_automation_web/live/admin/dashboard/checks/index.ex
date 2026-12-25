# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Checks.Index do
  @moduledoc """
  Checks and learning (#41, design board Checks) at `/admin/dashboard/automation/checks`: what a
  run's work is checked by, what the checks found, and what the site learned from its reviewers.

  The page itself is a frame: each section is a `:panel` part of `automation.checks`
  (`MishkaAutomation.Events.checks_page/0`, `MishkaAutomation.Hooks.ChecksPage`), a live component
  that reads by itself, and a plugin on `"checks:sections"`
  (`MishkaAutomation.Events.checks_sections/0`) is handed `%{page:, context:, sections:}` and hides
  or reorders them. What a section is given, hears and asks is in
  `MishkaAutomationWeb.Checks.Section`. The head's buttons are the page's `:header_action` parts; one
  whose `area` is `"one_site"` is pale on All sites and says why.

  A site admin sees their site, a master the picked one, or every site on All sites, where a section
  that is one site's says so. The page opens with its own permission or the workflows';
  `MishkaAutomation.Settings.Features` (`:checks`) hides it.

  Live: it follows `MishkaAutomation.Topics.checks/1` and what each section names (`topics/1`), and
  tells the sections what moved, a burst together (`LivePage.heard_row/4`).

  ## Test ids

  `automation-checks-page`, `checks-evals` (`MishkaAutomationWeb.Evals.Pill`), `checks-eval-set`
  (`MishkaAutomationWeb.Checks.EvalSet`), each `checks-section-<key>` and `checks-head-<key>`; the
  sections' own in their modules.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.checks")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Events, Topics}
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.Checks.{EvalSet, Section}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Evals.Pill
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, PageParts, Windows}
  alias MishkaGervaz.Toast
  alias MishkaInstaller.Event.Hook

  @page Events.checks_page()
  @areas ~w(top proof learning)
  @eval_set "checks-eval-set"

  @impl true
  def mount(_params, _session, socket) do
    case Features.on?(:checks) do
      true -> {:ok, mounted(socket)}
      false -> {:ok, push_navigate(socket, to: Routes.overview_path())}
    end
  end

  defp mounted(%{assigns: %{current_user: user}} = socket) do
    reader = AccessPermissions.with_permissions(user)

    context = %{
      actor: reader,
      site_id: user.site_id,
      all_sites: is_nil(user.site_id),
      params: %{}
    }

    sections = sections(context)

    socket
    |> assign(page_title: gettext("Checks and learning"), context: context, sections: sections)
    |> assign(head: PageParts.all(@page, :header_action, context), moved: MapSet.new())
    |> Ask.attach()
    |> Windows.attach()
    |> assign(:shown_windows, [])
    |> attach_hook(:checks_windows, :after_render, &closed/1)
    |> Toast.attach()
    |> MishkaAutomationWeb.Live.tables(&topics(&1, sections), &moved/1, halt: false)
  end

  # A window or drawer that closed, however it did: its section hears `{:closed, id}`.
  defp closed(%{assigns: %{open_windows: open, shown_windows: shown}} = socket) do
    for id <- shown, id not in open, do: send(self(), {:closed, id})
    assign(socket, :shown_windows, Enum.to_list(open))
  end

  @doc """
  The sections of the page for `context`: the `:panel` parts of `automation.checks`, as the plugins
  of `"checks:sections"` leave them.
  """
  @spec sections(map()) :: [PageParts.Part.t()]
  def sections(context) do
    parts = PageParts.all(@page, :panel, context)

    case Hook.call(Events.checks_sections(), %{page: @page, context: context, sections: parts}) do
      %{sections: kept} when is_list(kept) -> Enum.filter(kept, &is_struct(&1, PageParts.Part))
      _other -> parts
    end
  end

  defp topics(site_id, sections) do
    own =
      for %{component: component} <- sections,
          component != nil and Code.ensure_loaded?(component) and
            function_exported?(component, :topics, 1),
          topic <- component.topics(site_id),
          do: topic

    Topics.checks(site_id) ++ EvalSet.topics(site_id) ++ own
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, update(socket, :context, &%{&1 | params: kept(params)})}

  # The words of the address, never a nested value.
  defp kept(params), do: Map.filter(params, fn {_name, value} -> is_binary(value) end)

  @impl true
  def handle_event("head", %{"key" => key} = params, %{assigns: %{head: head}} = socket) do
    case Enum.find(head, &(&1.key == key)) do
      nil -> {:noreply, socket}
      %{handle: nil} -> {:noreply, tell(socket, {:head, key, params})}
      %{handle: {module, function}} -> {:noreply, apply(module, function, [socket, params])}
    end
  end

  # The answer of a question a section asked, back to that section alone.
  def handle_event("section_answer", %{"section" => id, "event" => event} = params, socket) do
    asked = params |> Map.get("params", %{}) |> Map.merge(Map.take(params, ["reason"]))
    {:noreply, tell(socket, {:answer, event, asked}, id)}
  end

  @impl true
  def handle_info({:checks_window, :open, id}, socket), do: {:noreply, Windows.open(socket, id)}

  def handle_info({:checks_window, :open, id, :drawer}, socket),
    do: {:noreply, Windows.open(socket, id, :drawer)}

  def handle_info({:checks_window, :close, id}, socket),
    do: {:noreply, Windows.close(socket, id)}

  def handle_info({:checks_ask, section, confirm, event, params}, socket) do
    asked = %{"section" => section, "event" => event, "params" => params}
    {:noreply, Ask.ask(socket, confirm, nil, "section_answer", asked)}
  end

  def handle_info({:checks_go, changes}, %{assigns: %{context: context}} = socket),
    do: {:noreply, push_patch(socket, to: Section.path(context, changes))}

  def handle_info({:checks_forget, stale?}, socket) do
    new_socket =
      socket.assigns.gervaz_toasts
      |> Enum.filter(&stale?.(&1.undo))
      |> Enum.reduce(socket, &Toast.dismiss(&2, &1.id))

    {:noreply, new_socket}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket) do
    new_socket =
      socket
      |> update(:moved, &MapSet.put(&1, topic))
      |> LivePage.heard_row(message, %{}, &moved/1)

    {:noreply, new_socket}
  end

  def handle_info(message, socket), do: {:noreply, tell(socket, message)}

  # Once for a burst. While the page was held its broadcasts waited unseen here, so on Resume none
  # is named and everything may have moved.
  defp moved(%{assigns: %{moved: topics}} = socket) do
    socket
    |> assign(:moved, MapSet.new())
    |> tell({:moved, if(MapSet.size(topics) == 0, do: :all, else: topics)})
  end

  defp tell(%{assigns: %{sections: sections}} = socket, message, only \\ nil) do
    for %{component: component} = part when component != nil <- sections,
        id = Section.id(part),
        only in [nil, id],
        do: send_update(component, id: id, heard: message)

    if only in [nil, @eval_set], do: send_update(EvalSet, id: @eval_set, heard: message)
    socket
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, placed: Enum.group_by(assigns.sections, &area/1), eval_set: @eval_set)

    ~H"""
    <div
      class={["relative flex flex-col gap-4", Components.design_text()]}
      data-testid="automation-checks-page"
    >
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Checks and learning")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          SidebarMenu.crumb(@current_user, "automation.trust"),
          %{label: gettext("Checks and learning")}
        ]}
      >
        <:sub>
          {gettext(
            "A step is done when its checks say so, not when the agent says so. What people reject becomes a lesson, and a lesson is tested before it changes a prompt."
          )}
        </:sub>
        <:actions>
          <.live_component module={Pill} id="checks-evals" user={@current_user} view={:parts} />
          <.live_component module={EvalSet} id={@eval_set} context={@context} />
          <span :for={part <- @head} title={cannot(part, @context)}>
            <Components.action_button
              variant={(Map.get(part, :tone) == :secondary && :secondary) || :primary}
              icon={part.icon}
              icon_size={13}
              icon_stroke="2.2"
              phx-click="head"
              phx-value-key={part.key}
              disabled={cannot(part, @context) != nil}
              class={["max-[640px]:h-11", Map.get(part, :tone) == :secondary && "h-10!"]}
              data-testid={"checks-head-" <> part.key}
            >
              {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
            </Components.action_button>
          </span>
        </:actions>
      </Components.page_head>

      <.section :for={part <- Map.get(@placed, "top", [])} part={part} context={@context} />
      <.pair
        parts={Map.get(@placed, "proof", [])}
        context={@context}
        columns="grid-cols-[minmax(0,1.45fr)_minmax(0,1fr)]"
      />
      <.pair
        parts={Map.get(@placed, "learning", [])}
        context={@context}
        columns="grid-cols-[minmax(0,1fr)_minmax(0,1fr)]"
      />
      <.section :for={part <- Map.get(@placed, "other", [])} part={part} context={@context} />

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp cannot(%{area: "one_site"}, %{site_id: nil}),
    do: gettext("Packs are one site's. Pick a site at the top first.")

  defp cannot(_part, _context), do: nil

  defp area(%{area: area}) when area in @areas, do: area
  defp area(_part), do: "other"

  attr(:parts, :list, required: true)
  attr(:context, :map, required: true)
  attr(:columns, :string, required: true)

  defp pair(assigns) do
    ~H"""
    <div :if={@parts != []} class={["grid items-start gap-4 max-[1100px]:grid-cols-1", @columns]}>
      <div :for={part <- @parts} class={["min-w-0", length(@parts) == 1 && "col-span-full"]}>
        <.section part={part} context={@context} />
      </div>
    </div>
    """
  end

  attr(:part, :map, required: true)
  attr(:context, :map, required: true)

  defp section(assigns) do
    ~H"""
    <div class="min-w-0" data-testid={"checks-section-" <> @part.key}>
      <PageParts.part part={@part} id={Section.id(@part)} context={@context} />
    </div>
    """
  end
end
