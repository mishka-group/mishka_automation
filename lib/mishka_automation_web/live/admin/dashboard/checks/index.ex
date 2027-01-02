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
  (`MishkaAutomation.Events.checks_sections/0`) is handed `%{page:, context:, sections:, tabs:}` and
  hides or reorders them and the tabs, or names a tab anew. What a section is given, hears and asks is
  in `MishkaAutomationWeb.Checks.Section`. The head's buttons are the page's `:header_action` parts.

  ## Tabs

  A section stands above the tabs (`area: "top"`) or in the tab its `area` names, `checks`, `findings`,
  `lessons` or `prompts`; any other brings a tab of its own. `tab` in the address says which is shown,
  the first for a word that is none. Only the sections of that tab are drawn, so only they read. A press
  on a tab leaves the words of the other tabs behind; what led to a tab from elsewhere
  (`MishkaAutomationWeb.Routes.checks_tab_path/2`) brings its own and puts the tabs in view.

  A site admin sees their site, a master the picked one, or every site on All sites, each record with its
  site. There a Site filter stands beside the tabs (`site` of the address): it keeps the tabs, their counts
  and what they show to one site, and goes with the reader from tab to tab; what stands above them counts
  every site. The page opens with its own permission or the workflows';
  `MishkaAutomation.Settings.Features` (`:checks`) hides it.

  The numbers that stand in more than one place are read once, here, and handed to every section
  (`MishkaAutomationWeb.Checks.Numbers`): "Needs you now", the count beside each tab, and how each check
  did in the last 30 days, which is read again once a minute at most, or when a pack changed.

  Live: it follows `MishkaAutomation.Topics.checks/1` and what each section names (`topics/1`), and
  tells the sections what moved, a burst together (`LivePage.heard_row/4`).

  ## Test ids

  `automation-checks-page`, `checks-tabs` (each `checks-tabs-<tab>`), `checks-tab` (`data-tab`),
  `checks-site` (the Site filter), `checks-evals` (`MishkaAutomationWeb.Evals.Pill`), `checks-eval-set`
  (`MishkaAutomationWeb.Checks.EvalSet`), each `checks-section-<key>` and `checks-head-<key>`; the
  sections' own in their modules.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.checks")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Events, Scope, Topics}
  alias MishkaAutomation.Hooks.ChecksPage
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.Checks.{EvalSet, Numbers, Packs, Section}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter, Undo}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Evals.Pill
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Windows}
  alias MishkaGervaz.Toast
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.JS

  @page Events.checks_page()
  @top "top"
  @eval_set "checks-eval-set"
  @site "checks-site"
  # How long the numbers of the last 30 days hold, in milliseconds.
  @month 60_000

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
      params: %{},
      numbers: nil
    }

    {sections, tabs} = frame(context)

    socket
    |> assign(page_title: gettext("Checks and learning"), context: context)
    |> assign(sections: sections, tabs: tabs, tab: nil, site: nil, of_site: nil)
    |> assign(head: PageParts.all(@page, :header_action, context), moved: MapSet.new())
    |> Ask.attach()
    |> Windows.attach()
    |> Leave.attach(params: ["tab", "new", "site"])
    |> assign(shown_windows: [], refresh_due: nil, month_at: %{})
    |> attach_hook(:checks_windows, :after_render, &closed/1)
    |> Toast.attach()
    |> MishkaAutomationWeb.Live.tables(&topics(&1, sections), &moved/1, halt: false)
    |> scoped()
    |> counted()
  end

  # What the tabs are of: the page's own sites, or the one they are narrowed to.
  defp scoped(%{assigns: %{site: nil, context: context}} = socket),
    do: assign(socket, :scope, context)

  defp scoped(%{assigns: %{site: site, of_site: numbers, context: context}} = socket) do
    scope = %{
      context
      | actor: Scope.at(context.actor, site),
        site_id: site,
        all_sites: false,
        numbers: numbers
    }

    assign(socket, :scope, scope)
  end

  # The numbers every section is handed, off the first paint.
  defp counted(socket) do
    case connected?(socket) do
      true -> Refresh.refresh(socket, &read/1, now: true)
      false -> socket
    end
  end

  # Those of the page, and those of the tabs when they are kept to one of its sites.
  defp read(%{assigns: %{context: context, scope: scope, site: site, month_at: at}}) do
    reads =
      for {of, context} <- Enum.uniq_by([{nil, context}, {site, scope}], &elem(&1, 0)) do
        month? = is_nil(at[of]) or System.monotonic_time(:millisecond) - at[of] >= @month
        {of, month?, Numbers.read(context, month?)}
      end

    fn -> for {of, month?, numbers} <- reads, do: {of, month?, numbers.()} end
  end

  # What a pack changed is read at once, the rest in its turn.
  defp counted_anew(%{assigns: %{context: %{site_id: site_id}}} = socket, topics) do
    case Section.moved?(topics, &Packs.topics/1, site_id) do
      true -> socket |> assign(:month_at, %{}) |> Refresh.refresh(&read/1, now: true)
      false -> Refresh.refresh(socket, &read/1)
    end
  end

  # A window or drawer that closed, however it did: its section hears `{:closed, id}`.
  defp closed(%{assigns: %{open_windows: open, shown_windows: shown}} = socket) do
    for id <- shown, id not in open, do: send(self(), {:closed, id})
    assign(socket, :shown_windows, Enum.to_list(open))
  end

  @doc """
  The sections of the page for `context`, the `:panel` parts of `automation.checks`, and its tabs, as
  the plugins of `"checks:sections"` leave them. A tab no section stands in is none.
  """
  @spec frame(map()) :: {[PageParts.Part.t()], [%{key: String.t(), label: String.t()}]}
  def frame(context) do
    parts = PageParts.all(@page, :panel, context)
    tabs = tabs(parts)
    seed = %{page: @page, context: context, sections: parts, tabs: tabs}

    handed =
      case Hook.call(Events.checks_sections(), seed) do
        %{} = handed -> handed
        _none -> seed
      end

    sections = listed(handed[:sections], &is_struct(&1, PageParts.Part), parts)
    own = Enum.map(tabs, & &1.key)
    stand = MapSet.new(sections, &place(&1, own))

    kept =
      handed[:tabs]
      |> listed(&match?(%{key: "" <> _key, label: "" <> _label}, &1), tabs)
      |> Enum.filter(&MapSet.member?(stand, &1.key))

    {sections, kept}
  end

  defp listed(given, kept?, _before) when is_list(given), do: Enum.filter(given, kept?)
  defp listed(_none, _kept?, before), do: before

  # The page's tabs, then one for each section that names none of them.
  defp tabs(parts) do
    own = ChecksPage.tabs()
    keys = Enum.map(own, & &1.key)

    own ++
      for(
        %{key: key, label: label} = part <- parts,
        place(part, keys) == key,
        do: %{key: key, label: label || key}
      )
  end

  # Where a section stands: above the tabs, in the tab its area names, or in its own.
  defp place(%{area: area, key: key}, tabs),
    do: if(area in [@top | tabs], do: area, else: key)

  defp topics(site_id, sections) do
    own =
      for %{component: component} <- sections,
          says?(component, :topics, 1),
          topic <- component.topics(site_id),
          do: topic

    Topics.checks(site_id) ++ EvalSet.topics(site_id) ++ own
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{tabs: tabs, tab: tab, site: site}} = socket) do
    kept = kept(params)
    shown = Enum.find_value(tabs, tab(tabs), &(&1.key == kept["tab"] && &1.key))
    of = site(socket.assigns.context, kept["site"])

    new_socket =
      socket
      |> update(:context, &%{&1 | params: if(of, do: kept, else: Map.delete(kept, "site"))})
      |> left({tab, site}, {shown, of})
      |> assign(:tab, shown)
      |> narrowed(of)
      |> drawn()

    {:noreply, new_socket}
  end

  defp tab([%{key: first} | _others]), do: first
  defp tab([]), do: nil

  # The site the tabs are kept to, one of those the page shows.
  defp site(%{all_sites: true}, given) do
    with id when is_binary(id) <- Helpers.uuid(given), {:ok, _site} <- SiteState.get(id) do
      id
    else
      _none -> nil
    end
  end

  defp site(_one_site, _given), do: nil

  # Another site's numbers are read at once; until then its tabs have none.
  defp narrowed(%{assigns: %{site: site}} = socket, site), do: scoped(socket)

  defp narrowed(socket, site) do
    new_socket =
      socket
      |> assign(site: site, of_site: nil)
      |> update(:month_at, &Map.take(&1, [nil]))
      |> scoped()

    if site, do: counted(new_socket), else: new_socket
  end

  # The sections of the tab or the site that was left go, so their windows and questions do too.
  defp left(socket, {nil, _site}, _shown), do: socket
  defp left(socket, same, same), do: socket

  defp left(%{assigns: %{open_windows: open}} = socket, _before, _shown),
    do: Enum.reduce(open, assign(socket, :question, nil), &Windows.close(&2, &1))

  # What is drawn: what stands above the tabs, and in the one that is shown.
  defp drawn(%{assigns: %{sections: sections, tab: tab} = assigns} = socket) do
    {top, others} = Enum.split_with(sections, &(area(&1, assigns) == @top))
    assign(socket, top: top, here: Enum.filter(others, &(area(&1, assigns) == tab)))
  end

  defp area(part, %{tabs: tabs}),
    do: place(part, Enum.map(ChecksPage.tabs(), & &1.key) ++ Enum.map(tabs, & &1.key))

  defp says?(nil, _name, _arity), do: false

  defp says?(component, name, arity),
    do: Code.ensure_loaded?(component) and function_exported?(component, name, arity)

  # The words of the address, never a nested value.
  defp kept(params), do: Map.filter(params, fn {_name, value} -> is_binary(value) end)

  @impl true
  def handle_event("head", %{"key" => key} = params, %{assigns: %{head: head}} = socket) do
    case Enum.find(head, &(&1.key == key)) do
      nil -> {:noreply, socket}
      %{handle: nil} = part -> {:noreply, tell_in(socket, part.area, {:head, key, params})}
      %{handle: {module, function}} -> {:noreply, apply(module, function, [socket, params])}
    end
  end

  # The answer of a question a section asked, back to that section alone.
  def handle_event("section_answer", %{"section" => id, "event" => event} = params, socket) do
    asked = params |> Map.get("params", %{}) |> Map.merge(Map.take(params, ["reason"]))
    {:noreply, tell(socket, {:answer, event, asked}, id)}
  end

  @impl true
  def handle_async(:refresh, {:ok, reads}, socket) do
    new_socket =
      reads |> Enum.reduce(socket, &numbers(&2, &1)) |> scoped() |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  # Nothing stands on them alone: what needs them keeps what it had.
  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, Refresh.refreshed(socket, &read/1)}

  # Of the page (nil), or of the site its tabs are kept to; of a site that was left nothing is kept.
  defp numbers(%{assigns: %{site: site}} = socket, {of, _month?, _numbers})
       when of not in [nil, site],
       do: socket

  defp numbers(socket, {nil, month?, numbers}),
    do:
      socket
      |> update(:context, &%{&1 | numbers: Map.merge(&1.numbers || %{}, numbers)})
      |> month(nil, month?)

  defp numbers(socket, {site, month?, numbers}),
    do: socket |> update(:of_site, &Map.merge(&1 || %{}, numbers)) |> month(site, month?)

  defp month(socket, _of, false), do: socket

  defp month(socket, of, true),
    do: update(socket, :month_at, &Map.put(&1, of, System.monotonic_time(:millisecond)))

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

  # The Site filter: another site has other lessons, packs and prompts, so what was picked of one goes.
  def handle_info({:site_picked, site}, %{assigns: %{tab: tab}} = socket),
    do: {:noreply, push_patch(socket, to: Routes.checks_path(%{"tab" => tab, "site" => site}))}

  def handle_info({:checks_tell, message}, socket), do: {:noreply, tell(socket, message)}

  # Its section may be in a tab that is not shown.
  def handle_info({:toast_undo, undo} = message, %{assigns: %{sections: sections}} = socket) do
    case Enum.find(sections, &undoes?(&1, undo)) do
      nil -> {:noreply, tell(socket, message)}
      part -> {:noreply, tell_in(socket, area(part, socket.assigns), message)}
    end
  end

  def handle_info({:checks_forget, stale?}, socket), do: {:noreply, Undo.forget(socket, stale?)}

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket) do
    new_socket =
      socket
      |> update(:moved, &MapSet.put(&1, topic))
      |> LivePage.heard_row(message, %{}, &moved/1)

    {:noreply, new_socket}
  end

  # The page's own read, and maybe a section's.
  def handle_info(:refresh_due, %{assigns: %{refresh_due: due}} = socket) when is_reference(due),
    do: {:noreply, socket |> Refresh.due(&read/1) |> tell(:refresh_due)}

  def handle_info(message, socket), do: {:noreply, tell(socket, message)}

  # Once for a burst. While the page was held its broadcasts waited unseen here, so on Resume none
  # is named and everything may have moved.
  defp moved(%{assigns: %{moved: topics}} = socket) do
    topics = if MapSet.size(topics) == 0, do: :all, else: topics

    socket
    |> assign(:moved, MapSet.new())
    |> counted_anew(topics)
    |> tell({:moved, topics})
  end

  defp undoes?(%{component: component}, undo),
    do: says?(component, :undoes?, 1) and component.undoes?(undo)

  # Opens the tab first, so that its sections are there to hear it.
  defp tell_in(%{assigns: %{tab: shown, tabs: tabs}} = socket, tab, message) do
    case tab == shown or not Enum.any?(tabs, &(&1.key == tab)) do
      true ->
        tell(socket, message)

      false ->
        send(self(), {:checks_tell, message})
        push_patch(socket, to: Section.tab_path(socket.assigns.scope, tab))
    end
  end

  # What is drawn hears it.
  defp tell(%{assigns: %{top: top, here: here, site: site}} = socket, message, only \\ nil) do
    for {part, site} <- Enum.map(top, &{&1, nil}) ++ Enum.map(here, &{&1, site}),
        %{component: component} when component != nil <- [part],
        id = Section.id(part, site),
        only in [nil, id],
        do: send_update(component, id: id, heard: message)

    eval_set = eval_set(site)
    if only in [nil, eval_set], do: send_update(EvalSet, id: eval_set, heard: message)
    socket
  end

  defp eval_set(nil), do: @eval_set
  defp eval_set(site), do: @eval_set <> "-" <> site

  @impl true
  def render(assigns) do
    assigns = assign(assigns, site_pick: @site, every: AdminSite.all())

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
          <.live_component module={EvalSet} id={eval_set(@site)} context={@scope} />
          <Components.action_button
            :for={part <- @head}
            variant={(Map.get(part, :tone) == :secondary && :secondary) || :primary}
            icon={part.icon}
            icon_size={13}
            icon_stroke="2.2"
            phx-click="head"
            phx-value-key={part.key}
            class={["max-[640px]:h-11", Map.get(part, :tone) == :secondary && "h-10!"]}
            data-testid={"checks-head-" <> part.key}
          >
            {words(part.label)}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <.section :for={part <- @top} part={part} context={@context} />

      <div class="flex flex-wrap-reverse items-end justify-between gap-x-4 gap-y-2.5 border-b border-[#ecebe6]">
        <Components.tabs
          id="checks-tabs"
          testid="checks-tabs"
          label={gettext("The parts of this page")}
          options={
            for tab <- @tabs,
                do: %{
                  value: tab.key,
                  label: words(tab.label),
                  count: Numbers.of_tab(@scope.numbers, tab.key)
                }
          }
          value={@tab}
          js={&JS.patch(Routes.checks_path(Map.put(Section.follows(@scope), "tab", &1)))}
          panel="checks-tab"
          list_class="flex max-w-full scroll-mt-20 gap-0.5 overflow-x-auto [scrollbar-width:none] [&::-webkit-scrollbar]:hidden [&>button]:flex-none"
        />
        <div :if={@context.all_sites} class="mb-2 flex items-center gap-2 max-[640px]:w-full">
          <span class="flex-none text-[11.5px] font-semibold text-[#6f6d68]">{gettext("Show")}</span>
          <.live_component
            module={SitePick}
            id={@site_pick}
            current_user={@context.actor}
            chosen={@site || @every}
            told
            testid={@site_pick}
          />
        </div>
      </div>
      <div
        id="checks-tab"
        role="tabpanel"
        aria-labelledby={"checks-tabs-#{@tab}"}
        class="flex flex-col gap-6"
        data-testid="checks-tab"
        data-tab={@tab}
      >
        <.section :for={part <- @here} part={part} context={@scope} site={@site} />
      </div>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp words(label), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)

  attr(:part, :map, required: true)
  attr(:context, :map, required: true)
  attr(:site, :string, default: nil)

  defp section(assigns) do
    ~H"""
    <div
      class="min-w-0 has-[>[data-none]]:hidden"
      data-testid={"checks-section-" <> @part.key}
    >
      <PageParts.part part={@part} id={Section.id(@part, @site)} context={@context} />
    </div>
    """
  end
end
