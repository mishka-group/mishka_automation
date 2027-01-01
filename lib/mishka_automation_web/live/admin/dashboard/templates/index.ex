# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Templates.Index do
  @moduledoc """
  The Templates page (#34) at
  `/admin/dashboard/automation/templates?cat=&q=&template=&step=&use=&site=`: the gallery of ready
  workflows on the left, the setup panel of the chosen one on the right
  (`MishkaAutomationWeb.Template.Setup`).

  "Use" on a card opens a short window (`MishkaAutomationWeb.Template.UseWindow`): the name and
  the template's questions, "Create and open in the builder" (a draft at the level the window names, no sandbox try)
  and "Set up step by step", which closes it on the panel's first step; the panel takes what was
  typed along. A saved template that asks which connection to use warns in the window about the
  connection answered, not the one in its saved draft (`MishkaAutomation.Template.needs/4`). The window is open while
  the address holds `use=1`, so a reload or Back shows what the address says.

  While the window or the panel holds anything typed, a link off the page asks "Discard your
  changes?" first (`MishkaCmsCoreWeb.Live.Admin.Leave`), and so does another card. Back and Forward
  are held over the window alone: the panel's own steps are addresses, and what was typed in it is
  there again when its address opens (`MishkaAutomation.Template.Page.Kept`).

  The page is thin. The templates are `MishkaAutomation.Template.list/1` (the plugins' with no
  query, the saved ones in one), read once in a block of its own (`Panel.read/3`) with card
  skeletons; the group chips and their counts (`Template.groups/1`) and the search
  (`Template.filter/3`, applied on Enter and when the field is left) work on that one list.
  Nine cards show first, then "Show {n} more of {total}", which a group or a search hides. The
  group, the search, the chosen template and the step are in the address, so a shared link opens
  the same view; no template in the address opens the first one. A template in the address that is
  not there for the person (removed, or never theirs) is not replaced by another: the page says
  "This template is no longer there." and takes `template`, `use` and `step` out of the address, and
  "Use" on a card checks its template first and refuses the same way, so a stale card never opens
  the window of another template.

  A saved template the person may change has a menu on its card (`MishkaAutomationWeb.Template.Parts.card_menu/1`):
  "Rename and describe" opens a window (`MishkaAutomationWeb.Template.RenameWindow`), "Update from
  its workflow" copies the workflow's draft again and "Remove" asks first. Each is the resource's
  own action (`:rename`, `:refresh`, `:destroy`), so its policies refuse anyone else, and the card
  list is read again once, with no skeleton, so the gallery shows the change at once.

  ## The site a template is set up on

  As on every admin page of the CMS, the page works in the site the person works in: a site
  admin's own, or the one a master picked in the top bar (`MishkaCmsCore.Accounts.AdminSite`),
  where the master is that site's admin and the forms run the site's actions. A master on All
  sites picks the site in the Use window's Site field (`MishkaAutomation.Template.Page.UseForm`)
  or in the Pick step's (`MishkaAutomation.Template.Page.SiteForm`), whatever number of sites
  there is; nothing picks it for them. A pick comes to the page as `{:site_picked, form, site_id}`
  and goes in the address (`site`, so a reload keeps it); the Use window and the setup panel are
  then given `%{actor:, site_id:}` for that site, read what the template needs there again and
  make the workflow there through the master's actions (`:master_use`,
  `:master_create_from_template`). The gallery, the card menus and the parts keep the page's own
  context.

  ## Following changes

  The page follows the saved templates of the site it shows (`MishkaAutomation.Topics.templates/1`
  through `MishkaAutomationWeb.Live.follow/2`, every site's for a master on All sites):
  a template saved, renamed, updated, removed or featured (`MishkaAutomation.TemplateFeature`) in
  another tab reads the cards again once for a burst (`LivePage.soon/2`), and the chosen one is
  read again only when it is the one that changed. It follows the site's connections too
  (`MishkaAutomation.Topics.connections/1`), which it hands to the setup panel, so a connection
  made, changed or deleted in another tab moves the panel's "It needs these connections". The sandbox try follows that one run's topics (`MishkaAutomation.Topics.run/1`) once the panel
  asks (`{:templates_follow, run_id}`), and the page hands each of those messages to the panel, as
  it hands the panel's forms' messages.

  ## Parts

  Through `MishkaCmsCoreWeb.Live.Admin.PageParts` for the page `automation.templates` (ours in
  `MishkaAutomation.Hooks.TemplatesPage`): `:header_action` (the buttons of the head; the one with the key `describe` is offered again where no template
  matches) and `:setup_step` (blocks another extension draws in the setup panel). Every part is given
  `%{actor:, site_id:}`.
  """

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`.
  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(MishkaAutomationWeb.SecretPage)

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.templates")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Plugins, SavedTemplate, Scope, Template, TemplateFeature, Topics}
  alias MishkaAutomation.Resources.Changes.FromTemplate
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Template.Need
  alias MishkaAutomation.Template.Page.{Kept, SiteForm, UseForm}
  alias MishkaAutomationWeb.{Components, Helpers, PageFilters, Routes, UIAdapter}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias MishkaAutomationWeb.Template.{Parts, RenameWindow, Setup, UseWindow}
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, Windows}
  alias MishkaGervaz.Toast

  @page MishkaAutomation.Events.templates_page()
  @first 9
  @names ~w(cat q template step use site)
  @use_form "template-use-"
  @search_class "h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-medium text-[#3a382f] outline-none transition-shadow focus:border-[#c3c1f0] focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]"

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(
        page_title: gettext("Templates"),
        context: context,
        use_context: context,
        params: %{},
        more: false,
        entry: nil,
        step: 1,
        used: false,
        use_needs: [],
        use_lacking: [],
        usual: nil,
        usual_for: nil,
        use_featured: false,
        may_feature: false,
        use_answers: %{},
        use_first: %{},
        use_level: 1,
        use_why: nil,
        use_projects: {[], nil},
        use_instead: %{},
        use_typed: Kept.nothing(),
        renaming: nil,
        followed: MapSet.new(),
        form_round: 0,
        header_parts: PageParts.all(@page, :header_action, context),
        setup_parts: PageParts.all(@page, :setup_step, context)
      )
      |> Windows.attach(start_over: :form_round, inline: [Setup.panel()])
      |> Leave.attach(
        params: ~w(template step use),
        changed?: &panel_typed?/1,
        discarded: &forget/1
      )
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&topics/1)
      |> read_gallery()

    {:ok, new_socket}
  end

  defp topics(site_id), do: Topics.templates(site_id) ++ Topics.connections(site_id)

  @impl true
  def handle_params(params, _uri, socket) do
    kept = params |> Params.address(@names) |> Map.reject(fn {_name, value} -> value == "" end)

    new_socket =
      socket
      |> assign(params: kept, step: step(kept["step"]))
      |> pick(kept["template"])
      |> place(kept["site"])
      |> read_usual()
      |> use_window(kept["use"] == "1")

    {:noreply, new_socket}
  end

  # What the last runs of the workflows made from the template cost on its site, read once for each
  # template and site shown; a template that calls no model has nothing to read.
  defp read_usual(%{assigns: %{entry: %{key: key} = entry, use_context: context}} = socket) do
    site_id = context.site_id

    case is_binary(site_id) and Parts.calls_model?(entry) and
           socket.assigns.usual_for != {key, site_id} do
      true ->
        socket
        |> assign(:usual_for, {key, site_id})
        |> Panel.read(:usual, fn ->
          {:ok, %{key: key, usual: SpendPage.template_usual(site_id, key, context.actor)}}
        end)

      false ->
        socket
    end
  end

  defp read_usual(socket), do: socket

  # The Use window follows the address: open while it holds `use=1`, closed once it does not.
  defp use_window(%{assigns: %{entry: %{} = entry, use_context: context}} = socket, true) do
    case connected?(socket) and not Windows.open?(socket.assigns, UseWindow.window()) do
      true ->
        typed = Kept.get(context.actor.id, entry.key)
        answers = Kept.answers(typed, entry, Template.default_answers(entry, context))
        needs = Template.needs(entry, context[:site_id], context.actor, answers)

        {level, why} = Template.start(entry, answers, context[:site_id])

        socket
        |> opened_again()
        |> assign(
          used: true,
          use_typed: typed,
          use_answers: answers,
          use_first: answers,
          use_level: level,
          use_why: why,
          use_projects: use_projects(entry, context, typed.meta["project_id"]),
          use_instead: Need.picked(needs, typed.meta["instead"]),
          use_needs: needs,
          use_lacking: Template.lacking(entry, context[:site_id], context.actor)
        )
        |> feature_state()
        |> Windows.open(UseWindow.window())

      false ->
        socket
    end
  end

  defp use_window(socket, _open) do
    case Windows.open?(socket.assigns, UseWindow.window()) do
      true -> Windows.close(socket, UseWindow.window())
      false -> socket
    end
  end

  # The projects its draft may be made in and the one picked first: the one typed before, when it is
  # among them. None with no site picked.
  defp use_projects(entry, context, typed) do
    {projects, first} = FromTemplate.projects(context[:site_id], entry, context.actor)
    {projects, Enum.find_value(projects, first, fn {_name, id} -> id == typed && id end)}
  end

  # Its form of the last time would show what was typed then, not since then in the panel.
  defp opened_again(%{assigns: %{used: true}} = socket),
    do: update(socket, :form_round, &(&1 + 1))

  defp opened_again(socket), do: socket

  # The site the template is set up on, see the moduledoc; the Use window's needs are read again
  # when it changes while the window is open.
  defp place(%{assigns: %{current_user: user, use_context: was, entry: entry}} = socket, picked) do
    site_id = site_for(user, picked)
    context = %{actor: user, site_id: site_id}
    new_socket = assign(socket, :use_context, context)

    case entry != nil and site_id != was.site_id and
           Windows.open?(socket.assigns, UseWindow.window()) do
      true ->
        first = Template.default_answers(entry, context)
        answers = Kept.moved(socket.assigns.use_answers, socket.assigns.use_first, first)
        needs = Template.needs(entry, site_id, context.actor, answers)
        instead = Need.picked(needs, %{})
        {_offered, project_id} = projects = use_projects(entry, context, nil)

        # A form that holds changes keeps what it has, so what is picked already is put in it.
        entry
        |> UseWindow.form_id(socket.assigns.form_round)
        |> MishkaGervaz.Form.Web.Live.put_values(%{instead: instead, project_id: project_id})

        new_socket
        |> assign(
          use_answers: answers,
          use_first: answers,
          use_instead: instead,
          use_needs: needs,
          use_projects: projects,
          use_lacking: Template.lacking(entry, site_id, context.actor)
        )
        |> feature_state()

      false ->
        new_socket
    end
  end

  # The panel hears what is typed in the Use window, so while that is open the window answers for it.
  defp panel_typed?(assigns),
    do: Windows.inline_dirty?(assigns) and not Windows.open?(assigns, UseWindow.window())

  # What was typed is thrown away, in the window and in the panel.
  defp forget(socket) do
    send_update(Setup, id: Setup.panel(), heard: :start_over)
    forget_kept(socket)
  end

  # What was typed is gone with the workflow made of it.
  defp forget_kept(%{assigns: %{entry: entry, current_user: user}} = socket) do
    if entry, do: Kept.drop(user.id, entry.key)
    socket
  end

  # Whether the template of the Use window is featured on its site, and whether the person may
  # change that there (the policies of `MishkaAutomation.TemplateFeature`).
  defp feature_state(
         %{assigns: %{entry: %{key: key}, use_context: %{actor: actor, site_id: site_id}}} =
           socket
       )
       when is_binary(site_id) do
    assign(socket,
      use_featured: Map.has_key?(Template.featured(site_id, actor), key),
      may_feature: may_feature?(actor, key, site_id)
    )
  end

  defp feature_state(socket), do: assign(socket, use_featured: false, may_feature: false)

  # A master on All sites features through the master's actions, the site named; anyone else
  # through the site's own, on their site.
  defp may_feature?(%{site_id: nil} = actor, key, site_id),
    do: MishkaAutomation.can_master_feature_template?(actor, key, site_id)

  defp may_feature?(actor, key, site_id),
    do: MishkaAutomation.can_feature_template?(actor, key, tenant: site_id)

  defp feature(true, key, %{site_id: nil} = actor, site_id),
    do: MishkaAutomation.master_feature_template(key, site_id, actor: actor)

  defp feature(false, key, %{site_id: nil} = actor, site_id),
    do: MishkaAutomation.master_unfeature_template(key, site_id, actor: actor)

  defp feature(true, key, actor, site_id),
    do: MishkaAutomation.feature_template(key, actor: actor, tenant: site_id)

  defp feature(false, key, actor, site_id),
    do: MishkaAutomation.unfeature_template(key, actor: actor, tenant: site_id)

  defp site_for(%{site_id: nil}, picked), do: active_site(picked)
  defp site_for(user, _picked), do: user.site_id

  defp active_site(site_id) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{active: true}} -> site_id
      _gone -> nil
    end
  end

  defp active_site(_none), do: nil

  defp read_gallery(socket) do
    context = socket.assigns.context
    Panel.read(socket, :gallery, fn -> {:ok, Template.list(context)} end)
  end

  defp step(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n in 1..4 -> n
      _other -> 1
    end
  end

  # The address names the template shown: read it only when it names another one.
  defp pick(%{assigns: %{entry: %{key: key}}} = socket, key), do: socket
  defp pick(socket, key), do: choose(socket, key)

  defp choose(socket, nil),
    do: assign(socket, :entry, socket.assigns.entry || first(socket.assigns.context))

  defp choose(socket, key) do
    case Template.fetch(key, socket.assigns.context) do
      {:ok, %{refused: nil} = entry} -> assign(socket, :entry, entry)
      {:ok, %{refused: sentence}} -> gone(socket, sentence)
      :error -> gone(socket)
    end
  end

  defp gone(socket, sentence \\ gettext("This template is no longer there.")) do
    socket
    |> assign(:entry, nil)
    |> put_flash(:error, sentence)
    |> patch(%{"template" => nil, "use" => nil, "step" => nil})
  end

  defp first(context) do
    with [module | _rest] <- MishkaAutomation.Template.Core.templates(),
         {:ok, entry} <- Template.fetch(Plugins.key(module), context) do
      entry
    else
      _none -> nil
    end
  end

  defp patch(socket, changes), do: push_patch(socket, to: socket |> query(changes) |> path())

  defp query(socket, changes),
    do:
      socket.assigns.params
      |> Map.merge(changes)
      |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

  defp path(query) when map_size(query) == 0, do: "/admin/dashboard/automation/templates"
  defp path(query), do: "/admin/dashboard/automation/templates?" <> URI.encode_query(query)

  ## What the person presses

  @impl true
  def handle_event("group", %{"cat" => cat}, socket),
    do: {:noreply, patch(socket, %{"cat" => blank_all(cat)})}

  def handle_event("filter", params, socket),
    do: {:noreply, patch(socket, PageFilters.changes(params, ["q"]))}

  def handle_event("clear", _params, socket),
    do: {:noreply, patch(socket, %{"cat" => nil, "q" => nil})}

  def handle_event("more", _params, socket), do: {:noreply, assign(socket, :more, true)}

  def handle_event("use", %{"template" => key}, socket) do
    new_socket =
      case Template.fetch(key, socket.assigns.context) do
        {:ok, %{refused: nil} = entry} ->
          use_card(socket, entry)

        {:ok, %{refused: sentence}} ->
          gone(socket, sentence)

        :error ->
          gone(socket)
      end

    {:noreply, new_socket}
  end

  # Under 1024 px the panel stands below the gallery: the focus takes the person there.
  def handle_event("step_by_step", _params, socket) do
    new_socket =
      socket
      |> patch(%{"use" => nil, "step" => "1"})
      |> Helpers.focus_after_submit(Setup.title_id())

    {:noreply, new_socket}
  end

  def handle_event("use_close", _params, socket) do
    case Windows.dirty?(socket.assigns) do
      false ->
        {:noreply, patch(socket, %{"use" => nil})}

      true ->
        body = gettext("What you typed in this window is lost.")

        discard =
          &(&1 |> Windows.discard(UseWindow.window()) |> forget() |> patch(%{"use" => nil}))

        {:noreply, Ask.discard(socket, body, discard)}
    end
  end

  def handle_event("template_feature", params, socket) do
    %{entry: entry, use_context: %{actor: actor, site_id: site_id}} = socket.assigns
    on? = params["featured"] == "true"

    new_socket =
      case feature(on?, entry.key, actor, site_id) do
        {:ok, _row} -> Toast.push(socket, :ok, featured_word(on?, entry.name))
        {:error, error} -> Toast.push(socket, :error, why(error))
      end

    {:noreply, feature_state(new_socket)}
  end

  def handle_event("template_rename", %{"template" => key}, socket) do
    case changeable(socket, key) do
      {:ok, entry} ->
        new_socket =
          socket
          |> assign(:renaming, entry)
          |> Windows.open(RenameWindow.window())

        {:noreply, new_socket}

      :error ->
        {:noreply, refused(socket)}
    end
  end

  def handle_event("template_refresh", %{"template" => key}, socket) do
    with {:ok, entry} <- changeable(socket, key),
         {:ok, _row} <-
           Scope.update(Template.saved_row(entry), :refresh, socket.assigns.context.actor) do
      new_socket =
        socket
        |> Toast.push(
          :ok,
          gettext("\"{$name}\" was updated from its workflow.", name: entry.name)
        )
        |> changed(key)

      {:noreply, new_socket}
    else
      :error -> {:noreply, refused(socket)}
      {:error, error} -> {:noreply, Toast.push(socket, :error, why(error))}
    end
  end

  def handle_event("template_remove", %{"template" => key}, socket) do
    case changeable(socket, key) do
      {:ok, entry} ->
        confirm = [
          title: gettext("Remove \"{$name}\"?", name: entry.name),
          body:
            gettext(
              "It leaves the Templates page. Workflows already made from it stay as they are. This cannot be taken back."
            ),
          tone: :danger,
          confirm_label: gettext("Remove")
        ]

        {:noreply, Ask.ask(socket, confirm, nil, "template_remove_now", %{"template" => key})}

      :error ->
        {:noreply, refused(socket)}
    end
  end

  def handle_event("template_remove_now", %{"template" => key}, socket) do
    with {:ok, entry} <- changeable(socket, key),
         :ok <-
           Scope.destroy(Template.saved_row(entry), :destroy, socket.assigns.context.actor) do
      new_socket =
        socket
        |> Toast.push(:info, gettext("\"{$name}\" was removed.", name: entry.name))
        |> removed(key)

      {:noreply, new_socket}
    else
      :error -> {:noreply, refused(socket)}
      {:error, error} -> {:noreply, Toast.push(socket, :error, why(error))}
    end
  end

  def handle_event("part", %{"kind" => "header_action", "key" => key} = params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # What was typed for the template shown is asked about before another card takes its place.
  defp use_card(%{assigns: %{entry: before} = assigns} = socket, entry) do
    changes = %{"template" => entry.key, "step" => nil, "use" => "1"}

    case before != nil and before.key != entry.key and Leave.changed?(assigns) do
      true -> Leave.open(socket, socket |> query(changes) |> path())
      false -> socket |> assign(:entry, entry) |> patch(changes)
    end
  end

  defp changeable(socket, key) do
    case Template.fetch(key, socket.assigns.context) do
      {:ok, %{saved?: true, manage?: true} = entry} -> {:ok, entry}
      _other -> :error
    end
  end

  defp refused(socket) do
    socket
    |> Toast.push(:error, gettext("You may not change this template, or it is no longer there."))
    |> read_gallery()
  end

  defp why(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp why(_error), do: gettext("You may not change this template.")

  defp featured_word(true, name),
    do: gettext("\"{$name}\" is featured for everyone on this site.", name: name)

  defp featured_word(false, name), do: gettext("\"{$name}\" is no longer featured.", name: name)

  defp changed(socket, key) do
    new_socket = read_gallery(socket)

    case socket.assigns.entry do
      %{key: ^key} -> choose(new_socket, key)
      _other -> new_socket
    end
  end

  defp removed(socket, key) do
    case socket.assigns.entry do
      %{key: ^key} ->
        socket
        |> assign(:entry, nil)
        |> read_gallery()
        |> patch(%{"template" => nil, "step" => nil})

      _other ->
        read_gallery(socket)
    end
  end

  defp blank_all(value) do
    case value == Template.all_group() do
      true -> nil
      false -> value
    end
  end

  ## What the panel and its forms say

  @impl true
  def handle_info({:templates_step, key, step}, socket),
    do: {:noreply, patch(socket, %{"template" => key, "step" => Integer.to_string(step)})}

  def handle_info({:templates_window, :open, id}, socket),
    do: {:noreply, Windows.open(socket, id)}

  def handle_info({:templates_window, :close, id}, socket),
    do: {:noreply, Windows.close(socket, id)}

  def handle_info({:form_saved, :create, %UseForm{workflow_id: workflow_id, name: name}}, socket) do
    new_socket =
      socket
      |> forget_kept()
      |> Windows.close(UseWindow.window())
      |> put_flash(
        :info,
        gettext("\"{$name}\" was created as a draft from the template.", name: name)
      )
      |> Routes.open_editor(workflow_id)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :update, %SavedTemplate{id: id, name: name}}, socket) do
    new_socket =
      socket
      |> Windows.close(RenameWindow.window())
      |> Toast.push(:ok, gettext("\"{$name}\" was renamed.", name: name))
      |> changed("saved." <> id)

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{resource: SavedTemplate, data: %{id: id}}
        },
        socket
      ) do
    new_socket =
      socket
      |> LivePage.soon(&read_gallery/1)
      |> reread_chosen("saved." <> id)

    {:noreply, new_socket}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{
          payload: %Ash.Notifier.Notification{resource: TemplateFeature}
        },
        socket
      ),
      do: {:noreply, socket |> LivePage.soon(&read_gallery/1) |> feature_state()}

  def handle_info({:templates_follow, run_id}, socket) do
    case MapSet.member?(socket.assigns.followed, run_id) do
      true ->
        {:noreply, socket}

      false ->
        Enum.each(Topics.run(run_id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
        {:noreply, update(socket, :followed, &MapSet.put(&1, run_id))}
    end
  end

  def handle_info({:site_picked, form, site_id}, socket) when form in [UseForm, SiteForm],
    do: {:noreply, patch(socket, %{"site" => site_id})}

  def handle_info({:template_answers, @use_form <> _round, answers} = message, socket) do
    send_update(Setup, id: Setup.panel(), heard: message)
    new_socket = socket |> use_level(answers) |> use_needs(answers)
    {:noreply, new_socket}
  end

  def handle_info(
        {:template_meta, @use_form <> _round, %{"instead" => picked}} = message,
        socket
      ) do
    send_update(Setup, id: Setup.panel(), heard: message)
    {:noreply, assign(socket, :use_instead, picked)}
  end

  def handle_info({:form_failed, "template-" <> _form = form_id, _failure}, socket),
    do: {:noreply, Helpers.to_refused(socket, form_id)}

  def handle_info(message, socket) do
    send_update(Setup, id: Setup.panel(), heard: message)
    {:noreply, socket}
  end

  defp reread_chosen(%{assigns: %{entry: %{key: key}}} = socket, key),
    do: LivePage.soon(socket, &choose_again/1)

  defp reread_chosen(socket, _key), do: socket

  defp choose_again(%{assigns: %{entry: %{key: key}}} = socket), do: choose(socket, key)
  defp choose_again(socket), do: socket

  defp use_level(%{assigns: %{entry: %{} = entry, use_context: context}} = socket, answers) do
    {level, why} = Template.start(entry, answers, context[:site_id])
    assign(socket, use_level: level, use_why: why)
  end

  defp use_level(socket, _answers), do: socket

  # What the Use window warns about follows the connection answered in it: the needs are read again
  # when the answers name another connection, once, and not on every keystroke.
  defp use_needs(%{assigns: %{entry: %{} = entry, use_context: context}} = socket, answers) do
    names = fn answers -> entry |> Template.wanted(answers) |> Enum.map(& &1.name) end

    case names.(answers) == names.(socket.assigns.use_answers) do
      true ->
        socket

      false ->
        needs = Template.needs(entry, context[:site_id], context.actor, answers)
        assign(socket, use_answers: answers, use_needs: needs)
    end
  end

  defp use_needs(socket, _answers), do: socket

  ## Drawing

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="templates-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Templates")}
        crumbs={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{label: gettext("Templates")}
        ]}
      >
        <:sub>
          {gettext(
            "Pick a ready workflow, connect what it needs, answer a short form and try it once. No code."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            icon={part.icon}
            class="h-10"
            phx-click="part"
            phx-value-kind="header_action"
            phx-value-key={part.key}
            data-testid={"templates-header-#{part.key}"}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <.async_result :let={entries} assign={@gallery}>
        <:loading>
          <Parts.skeletons />
        </:loading>
        <:failed :let={_reason}>
          <Components.card>
            <Components.list_state
              status={:error}
              title={gettext("The templates could not be read")}
              text={gettext("Try again in a moment.")}
            >
              <:action>
                <Components.action_button
                  phx-click="panel_retry"
                  phx-value-key="gallery"
                  data-testid="templates-retry"
                >
                  {gettext("Try again")}
                </Components.action_button>
              </:action>
            </Components.list_state>
          </Components.card>
        </:failed>
        <.gallery
          entries={entries}
          params={@params}
          more={@more}
          entry={@entry}
          step={@step}
          context={@use_context}
          usual={@usual}
          setup_parts={@setup_parts}
          describe?={Enum.any?(@header_parts, &(&1.key == "describe"))}
        />
      </.async_result>

      <UseWindow.window
        :if={@used and @entry != nil}
        entry={@entry}
        needs={@use_needs}
        instead={@use_instead}
        lacking={@use_lacking}
        level={@use_level}
        why={@use_why}
        projects={elem(@use_projects, 0)}
        project_id={elem(@use_projects, 1)}
        usual={@usual}
        context={@use_context}
        typed={@use_typed}
        answers={@use_first}
        featured={@use_featured}
        may_feature={@may_feature}
        round={@form_round}
      />

      <RenameWindow.window
        :if={@renaming != nil}
        entry={@renaming}
        context={@context}
        round={@form_round}
      />

      <Leave.guard
        changed?={Leave.changed?(assigns)}
        question={@question}
        back?={not panel_typed?(assigns)}
      />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:entries, :list, required: true)
  attr(:params, :map, required: true)
  attr(:more, :boolean, required: true)
  attr(:entry, :map, default: nil)
  attr(:step, :integer, required: true)
  attr(:context, :map, required: true)
  attr(:setup_parts, :list, required: true)
  attr(:usual, :any, default: nil)
  attr(:describe?, :boolean, required: true)

  defp gallery(assigns) do
    cat = assigns.params["cat"] || Template.all_group()
    q = assigns.params["q"]
    list = Template.filter(assigns.entries, cat, q)
    narrowed = cat != Template.all_group() or q not in [nil, ""]
    shown = if narrowed or assigns.more, do: list, else: Enum.take(list, @first)

    assigns =
      assign(assigns,
        cat: cat,
        q: q,
        groups: Template.groups(assigns.entries),
        shown: shown,
        total: length(list),
        search_class: @search_class,
        nothing_fits: nothing_fits(assigns.describe?),
        hidden?: narrowed and assigns.entry != nil and not listed?(list, assigns.entry),
        can_more: not narrowed and not assigns.more and length(list) > @first
      )

    ~H"""
    <div class="flex flex-wrap items-center gap-2" data-testid="templates-groups">
      <Parts.chip :for={chip <- @groups} chip={chip} on={chip.value == @cat} />
      <span class="flex-auto"></span>
      <PageFilters.form id="templates-search-form" class="w-full sm:w-[250px]">
        <PageFilters.search
          id="templates-q"
          name="q"
          value={@q}
          placeholder={gettext("Search templates…")}
          class={@search_class}
          debounce="300"
        />
      </PageFilters.form>
    </div>

    <div class="grid items-start gap-4 lg:grid-cols-[minmax(0,1fr)_392px]">
      <div>
        <div
          :if={@shown != []}
          class="grid grid-cols-1 gap-3.5 sm:grid-cols-2 xl:grid-cols-3"
          data-testid="templates-gallery"
        >
          <Parts.card
            :for={entry <- @shown}
            entry={entry}
            on={@entry != nil and entry.key == @entry.key}
            needs={Parts.needs_words(entry.needs)}
          />
        </div>
        <Components.card :if={@shown == []} testid="templates-empty">
          <Components.list_state
            status={:empty}
            title={gettext("No template matches")}
            text={@nothing_fits}
          >
            <:action>
              <Components.action_button
                :if={@describe?}
                phx-click="part"
                phx-value-kind="header_action"
                phx-value-key="describe"
                data-testid="templates-empty-describe"
              >
                {gettext("Describe what you want")}
              </Components.action_button>
              <Components.action_button phx-click="clear" data-testid="templates-show-all">
                {gettext("Show all templates")}
              </Components.action_button>
            </:action>
          </Components.list_state>
        </Components.card>
        <div :if={@can_more} class="mt-3.5 flex justify-center">
          <Components.action_button phx-click="more" data-testid="templates-more">
            {gettext("Show {$n} more of {$total}", n: @total - 9, total: @total)}
          </Components.action_button>
        </div>
      </div>

      <div
        :if={@entry}
        class={if @hidden?, do: "hidden", else: "contents"}
        data-testid="templates-setup"
        data-hidden={@hidden? && "true"}
      >
        <.live_component
          module={Setup}
          id={Setup.panel()}
          entry={@entry}
          step={@step}
          context={@context}
          usual={@usual}
          setup_parts={@setup_parts}
        />
      </div>
    </div>
    """
  end

  # The setup beside the gallery is of a card a person sees: a search that hides the card hides it
  # too, still holding what was typed in it.
  defp listed?(entries, %{key: key}), do: Enum.any?(entries, &(&1.key == key))

  defp nothing_fits(true) do
    gettext(
      "Nothing fits these words in this group. You can also describe what you want, and the assistant drafts it."
    )
  end

  defp nothing_fits(false), do: gettext("Nothing fits these words in this group.")
end
