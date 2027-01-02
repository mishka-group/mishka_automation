# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Index do
  @moduledoc """
  Knowledge (#39, #233, design board Knowledge) at
  `/admin/dashboard/automation/knowledge?site=&mem=&scope=&kind=&by=&q=&per=`: the second brain every
  run can read. Its memories, five numbers, Find by meaning, the scopes from narrow to wide, the
  trail of replaced notes, the notes themselves and what runs read today.

  The page is a frame. Every section is a `:panel` part of `automation.knowledge`
  (`MishkaAutomation.Events.knowledge_page/0`) on the core's `"dashboard:page_parts"`: the page's
  own come from `MishkaAutomation.Hooks.KnowledgePage` (`MishkaAutomationWeb.Knowledge.Sections`),
  and an extension adds its own the same way. A plugin on `"knowledge:sections"`
  (`MishkaAutomation.Events.knowledge_sections/0`) is handed `%{page:, context:, sections:}` and
  answers the sections to draw. The head's buttons are `:header_action` parts of the same page.

  ## The address

  The page owns its address (`MishkaCmsCoreWeb.Live.Admin.UrlNames`): `site` (a master on All sites
  narrows the page to one), `mem` (a memory card),
  `scope` (a ring), `kind` (`art`, `chat`, `file`, `les`), `by` (who added a note), `q` (Find by
  meaning's question) and `per` (how many notes show, 8, then 4 more at a time, at most 48).
  The notes' cards (`MishkaAutomation.KnowledgeNote`'s `:knowledge_notes`) and the memory cards
  (`MishkaAutomation.KnowledgeMemory`'s `:knowledge_memories`) are gervaz tables that read it.

  ## The reads

  Each block reads off the first paint (`MishkaCmsCoreWeb.Live.Admin.Panel.read/3`, through
  `MishkaAutomation.Knowledge.PageReads`): the numbers (four queries), the kinds of the notes for
  the filters (one, two with a memory), the trail (one) and, for a question, the search. The three
  tables read their own rows, a page at a time, streamed.

  ## What the presses do

    * A memory card shows only its notes; pressed again, all of them. A ring does the same for a
      scope, and the chip above the notes clears both. The kind segments keep to one kind.
    * Show 4 more adds four cards (`per`); past 48 the page says to use the search.
    * Find by meaning searches as the person (`caller: :page`) after a short pause in typing; an
      example question is searched as it is pressed. A hit opens its note.
    * Add a memory and Add a note open their gervaz forms in a window; a saved one slides into
      its cards with a toast.
    * A memory system's chip opens a drawer: what the built-in one keeps, what a linked one is
      and which memories read it, and how a plugin adds another (#243). The built-in and the
      linked drawers list the items that wait or failed, with Try again and Skip
      (`MishkaAutomation.KnowledgeItem`'s `:knowledge_waiting_items`).
    * With a memory of a linked system picked, the Notes say its pages are searched where they
      are, and Add a note is not offered: such a memory keeps no notes.
    * Capture (#237) saves a link, a text, a file or a chat message through
      `MishkaAutomation.Knowledge.Capture.start/4`; its steps light up as the job reaches
      them, and once it asks, a press of This workflow, The project, Only me or The whole site
      places the note (`Capture.place/4`); when the press alone does not say which memory or
      workflow, a window asks (`MishkaAutomation.Knowledge.Page.CapturePlaceForm`). Cancel
      keeps nothing (`Capture.cancel/2`), and a press on a capture placed meanwhile says nothing
      twice. While one runs or asks, a Save sent any way (the button, Enter in the box) starts
      nothing: the form refuses it and a toast says why. After a Save the form starts over on
      the kind the person picked (`capture_source`), not on Link.
    * Asking to be shared wider lists the open share requests (#235): Approve opens its window,
      Keep narrow asks first, and each answer's message has Undo; whoever asked may Take it back
      (`MishkaAutomationWeb.Knowledge.ShareActions`). Every answer goes through the request's
      card, as Decisions answers it.
    * `?run=<id>` keeps the notes to those that run read (a run's "What it read"), with a chip
      that clears it.

  ## Whose notes

  A site admin sees their site, and another site's notes are never read. A master sees the site picked in
  the head, and on All sites every site's: each card, row and hit says its site, the numbers count them
  all with the queries of one site (`MishkaAutomation.Scope.reading/3`), Find by meaning searches them all
  (`MishkaAutomation.Knowledge.Search.Everywhere`), and the Site filter beside the head's buttons narrows
  the page to one, which then is that site's page. Another person's own notes stay theirs, for a master
  too. A window that adds something asks for the site, and what is done to a row is done on the row's site
  (`MishkaAutomation.Scope.on_site/2`), whatever the browser sent.

  Live: it follows the site's notes, memories and searches (`MishkaAutomation.Topics.knowledge/1`):
  a new note or memory slides into its cards, a search of a run into Read by runs today, and the
  numbers are read again once for a burst. The Live button of the head holds them.

  Below 1100px the side column goes under the notes; below 640px it is the phone design, one
  column.

  ## Test ids

  `automation-knowledge-page`, `knowledge-section-<key>`, `knowledge-head-<key>`,
  `knowledge-site` (the Site filter), `knowledge-memory-window`, `knowledge-memory-save`,
  `knowledge-note-window`, `knowledge-note-save`, `knowledge-system-drawer` (with
  `knowledge-system-drawer-<built-in|linked|store|plugin>`, `knowledge-system-pages`, `knowledge-system-notes`, `knowledge-system-plugin-note`,
  `knowledge-system-memory`, `knowledge-system-waiting`), `knowledge-capture-place-window`,
  `knowledge-capture-place-save`; the sections' own in `MishkaAutomationWeb.Knowledge.Sections`
  and `MishkaAutomationWeb.Knowledge.CaptureSection`.
  """

  use MishkaCmsCore.ExtensionLiveView

  require Ash.Query

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.knowledge")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Knowledge.{
    Capture,
    Eval,
    NoteForm,
    NotePage,
    Numbers,
    PageReads,
    Share,
    Systems
  }

  alias MishkaAutomation.Knowledge.Page.{CaptureForm, CapturePlaceForm}

  alias MishkaAutomation.{
    KnowledgeCapture,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeSource,
    Scope,
    Topics
  }

  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Control.SitePick
  alias MishkaAutomationWeb.Evals.Pill
  alias MishkaAutomationWeb.Knowledge.{Sections, ShareActions, SourceActions, TidyActions, Words}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.RuntimePreview
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, UrlNames, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind
  alias MishkaInstaller.Event.Hook
  alias Phoenix.LiveView.{AsyncResult, JS}

  @page MishkaAutomation.Events.knowledge_page()
  @params ~w(site mem scope kind by run q per)
  @kinds NoteForm.kind_words()
  @memory_window "knowledge-memory-window"
  @note_window "knowledge-note-window"
  @drawer "knowledge-system-drawer"
  @place_window "knowledge-capture-place-window"
  @capture "knowledge-capture"
  @source_window "knowledge-source-window"
  @notes [
    prefix: "kn",
    filters: [:mem, :scope, :kind, :by, :run],
    page_size: "per",
    defaults: %{"per" => "8"}
  ]
  @memories [prefix: "km", filters: [:picked]]
  @memory_area [
    "admin:dashboard:automation:knowledge:memory",
    "admin:api:automation:knowledge:memory"
  ]
  @settings_area ["admin:dashboard:automation:settings"]
  @shown_memories 50
  @write_area [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]

  @impl true
  def mount(_params, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)
    context = %{actor: user, site_id: user.site_id}

    new_socket =
      socket
      |> assign(page_title: gettext("Knowledge"), reader: user, filters: %{}, started?: false)
      |> assign(every_site?: is_nil(user.site_id), person: user)
      |> assign(numbers: AsyncResult.loading(), kinds: AsyncResult.loading())
      |> assign(trail: AsyncResult.loading(), find: AsyncResult.ok(nil))
      |> assign(evals: AsyncResult.loading(), evals_on?: Features.on?(:evals))
      |> assign(notes_state: nil, memories_state: nil, drawer: nil, drawer_memories: [])
      |> assign(drawer_size: AsyncResult.loading())
      |> assign(form_round: 0)
      |> assign(capture: AsyncResult.ok(nil), capture_error: nil, capture_round: 0)
      |> assign(capture_kept: nil, capture_source: "link", tidying: nil)
      |> assign(place_defaults: nil, placer: user, source_drawer: nil)
      |> assign(source_editing: nil, source_editor: user)
      |> ShareActions.attach()
      |> assign(may: may(user), header_parts: PageParts.all(@page, :header_action, context))
      |> assign(sections: sections(context))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round, inline: ["knowledge-capture-form"])
      |> Leave.attach(params: [])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &read_soon/1, halt: false)

    {:ok, new_socket}
  end

  @doc """
  What the page follows: the site's Knowledge, its captures with their items and spaces, its
  sources, and its eval runs (the Evals button).
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id),
    do:
      Topics.knowledge(site_id) ++
        Topics.knowledge_capture(site_id) ++
        Topics.knowledge_source(site_id) ++ Topics.eval_runs(site_id)

  defp may(user),
    do: %{
      memory?: AccessPermissions.match?(user, %{}, permissions: @memory_area),
      write?: AccessPermissions.match?(user, %{}, permissions: @write_area),
      settings?: AccessPermissions.match?(user, %{}, permissions: @settings_area)
    }

  @doc """
  The sections of the page for `context`: the `:panel` parts of `automation.knowledge`, as the
  plugins of `"knowledge:sections"` leave them.
  """
  @spec sections(map()) :: [PageParts.Part.t()]
  def sections(context) do
    parts = PageParts.all(@page, :panel, context)

    case Hook.call(MishkaAutomation.Events.knowledge_sections(), %{
           page: @page,
           context: context,
           sections: parts
         }) do
      %{sections: kept} when is_list(kept) -> Enum.filter(kept, &is_struct(&1, PageParts.Part))
      _other -> parts
    end
  end

  @impl true
  def handle_params(params, uri, socket) do
    filters =
      params
      |> Helpers.address(@params, ~w(site mem by run))
      |> Map.reject(fn {name, value} ->
        value == "" or (name == "kind" and value not in @kinds) or
          (name == "site" and not filterable?(socket, value))
      end)

    before = socket.assigns.filters

    new_socket =
      socket
      |> assign(filters: filters)
      |> look_at(before["site"] != filters["site"])
      |> assign(notes_state: UrlNames.decode(filters, uri, KnowledgeNote, @notes))
      |> assign(
        memories_state:
          UrlNames.decode(%{"picked" => filters["mem"]}, uri, KnowledgeMemory, @memories)
      )
      |> read_first()
      |> read_kinds(Map.drop(before, ~w(q per kind)) != Map.drop(filters, ~w(q per kind)))
      |> read_find(before["q"] != filters["q"])

    {:noreply, new_socket}
  end

  # Only a master on All sites narrows the page to a site, and only to one there is.
  defp filterable?(%{assigns: %{every_site?: every_site?}}, site_id),
    do: every_site? and match?({:ok, _site}, SiteState.get(site_id))

  # Who the page reads as: a master who narrowed it to a site is that site's admin from here on, in
  # every read, table and window. What was read of the other sites is read again.
  defp look_at(socket, false), do: socket

  defp look_at(%{assigns: %{person: person, filters: filters}} = socket, true) do
    reader = if site = filters["site"], do: Scope.on_site(person, site), else: person

    socket
    |> assign(reader: reader, started?: false, drawer: nil, source_drawer: nil)
    |> assign(numbers: AsyncResult.loading(), kinds: AsyncResult.loading())
    |> assign(trail: AsyncResult.loading(), find: AsyncResult.ok(nil))
    |> assign(capture: AsyncResult.ok(nil), capture_error: nil, capture_kept: nil)
    |> new_capture_form()
  end

  defp read_first(%{assigns: %{started?: false}} = socket) do
    case connected?(socket) do
      true ->
        socket
        |> assign(started?: true)
        |> read_blocks()
        |> read_kinds(true)
        |> read_capture()
        |> read_find(true)

      false ->
        socket
    end
  end

  defp read_first(socket), do: socket

  defp read_blocks(socket) do
    user = socket.assigns.reader
    site_id = site_id(socket)

    socket
    |> Panel.read(:numbers, fn -> PageReads.numbers(user, site_id) end)
    |> Panel.read(:trail, fn -> PageReads.trail(user, site_id) end)
    |> read_evals()
  end

  # A suite is one site's, so All sites has no one result to show.
  defp read_evals(socket) do
    user = socket.assigns.reader
    site_id = site_id(socket)

    case socket.assigns.evals_on? and is_binary(site_id) do
      true -> Panel.read(socket, :evals, fn -> Eval.last_run(user, site_id) end)
      false -> socket
    end
  end

  defp read_kinds(%{assigns: %{started?: true}} = socket, true) do
    user = socket.assigns.reader
    site_id = site_id(socket)
    filters = socket.assigns.filters
    Panel.read(socket, :kinds, fn -> PageReads.kinds(user, site_id, filters) end)
  end

  defp read_kinds(socket, _changed?), do: socket

  defp read_find(%{assigns: %{started?: true, filters: %{"q" => question}}} = socket, true) do
    user = socket.assigns.reader
    site_id = site_id(socket)
    Panel.read(socket, :find, fn -> PageReads.find(user, site_id, question) end)
  end

  defp read_find(%{assigns: %{started?: true}} = socket, true),
    do: assign(socket, find: AsyncResult.ok(nil))

  defp read_find(socket, _changed?), do: socket

  defp read_soon(socket) do
    socket
    |> read_blocks()
    |> read_kinds(true)
    |> read_progress()
  end

  # The person's capture under way, for a writer of Knowledge.
  defp read_capture(%{assigns: %{may: %{write?: true}}} = socket) do
    user = socket.assigns.reader
    site_id = site_id(socket)
    Panel.read(socket, :capture, fn -> {:ok, Capture.current(user, site_id)} end)
  end

  defp read_capture(socket), do: socket

  # How far the note of a capture that asks is embedded, read off the page's process. The answer
  # is kept only while that capture still asks (`handle_async/3`).
  defp read_progress(socket) do
    case under_way(socket) do
      %KnowledgeCapture{state: :asking} = capture ->
        MishkaGervaz.Messages.start_async(socket, :capture_progress, fn ->
          {capture.id, Map.get(Capture.progress([capture]), capture.id)}
        end)

      _none ->
        socket
    end
  end

  defp under_way(%{
         assigns: %{capture: %AsyncResult{ok?: true, result: %KnowledgeCapture{} = capture}}
       }),
       do: capture

  defp under_way(_socket), do: nil

  @impl true
  def handle_async(:capture_progress, {:ok, {id, progress}}, socket) do
    case under_way(socket) do
      %{id: ^id, state: :asking} = capture ->
        {:noreply, assign(socket, capture: AsyncResult.ok(%{capture | progress: progress}))}

      _other ->
        {:noreply, socket}
    end
  end

  def handle_async(:capture_progress, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_async(:knowledge_tidy, {:ok, {:ok, memory, preview}}, socket),
    do: {:noreply, socket |> assign(tidying: nil) |> TidyActions.ask(memory, preview)}

  def handle_async(:knowledge_tidy, _refused_or_exit, socket) do
    new_socket =
      socket
      |> assign(tidying: nil)
      |> Toast.push(:warn, gettext("Its notes could not be read. Try again."))

    {:noreply, new_socket}
  end

  # The site the page shows: a person's own, the one a master picked or narrowed it to, nil for every site.
  defp site_id(socket), do: socket.assigns.reader.site_id

  defp on_site(socket, site_id), do: Scope.on_site(socket.assigns.reader, site_id)

  ## Presses

  @impl true
  def handle_event("knowledge_memory", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, patch(socket, %{"mem" => toggled(socket, "mem", id), "per" => nil})}

  def handle_event("knowledge_scope", %{"scope" => scope}, socket) when is_binary(scope),
    do: {:noreply, patch(socket, %{"scope" => toggled(socket, "scope", scope), "per" => nil})}

  def handle_event("knowledge_kind", %{"kind" => kind}, socket) when is_binary(kind),
    do:
      {:noreply, patch(socket, %{"kind" => if(kind == "all", do: nil, else: kind), "per" => nil})}

  def handle_event("knowledge_clear", _params, socket),
    do:
      {:noreply,
       patch(socket, %{"mem" => nil, "scope" => nil, "by" => nil, "run" => nil, "per" => nil})}

  def handle_event("knowledge_clear_all", _params, socket),
    do:
      {:noreply,
       patch(socket, %{
         "mem" => nil,
         "scope" => nil,
         "by" => nil,
         "run" => nil,
         "kind" => nil,
         "per" => nil
       })}

  def handle_event("knowledge_more", _params, socket) do
    per = min(Sections.per(socket.assigns.filters) + 4, NoteForm.max_page())
    {:noreply, patch(socket, %{"per" => Integer.to_string(per)})}
  end

  def handle_event("knowledge_find", %{"q" => question}, socket) when is_binary(question),
    do: {:noreply, patch(socket, %{"q" => question |> String.trim() |> String.slice(0, 1000)})}

  def handle_event("knowledge_try", %{"q" => question}, socket) when is_binary(question),
    do: {:noreply, patch(socket, %{"q" => question})}

  def handle_event("knowledge_system", %{"key" => key}, socket) when is_binary(key) do
    drawer = drawer_for(key)

    new_socket =
      socket
      |> assign(drawer: drawer, drawer_memories: linked_memories(socket.assigns.reader, drawer))
      |> read_size(drawer)
      |> Windows.open(@drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event(
        "knowledge_add_memory",
        _params,
        %{assigns: %{may: %{memory?: true}}} = socket
      ),
      do: {:noreply, socket |> update(:form_round, &(&1 + 1)) |> Windows.open(@memory_window)}

  def handle_event("head_automation.knowledge.add_note", _params, socket) do
    case Enum.any?(socket.assigns.header_parts, &(&1.key == "automation.knowledge.add_note")) do
      true -> {:noreply, socket |> update(:form_round, &(&1 + 1)) |> Windows.open(@note_window)}
      false -> {:noreply, socket}
    end
  end

  def handle_event("head_automation.knowledge.add_source", params, socket),
    do: handle_event("knowledge_add_source", params, socket)

  def handle_event("knowledge_add_source", _params, %{assigns: %{may: %{write?: true}}} = socket),
    do: {:noreply, open_source_form(socket, nil)}

  def handle_event(
        "knowledge_edit_source",
        %{"id" => id},
        %{assigns: %{may: %{write?: true}}} = socket
      )
      when is_binary(id) do
    new_socket =
      case SourceActions.read(socket, id) do
        {:ok, source} ->
          socket |> Windows.close(SourceActions.drawer_id()) |> open_source_form(source)

        :error ->
          Toast.push(socket, :warn, gettext("This source is gone."))
      end

    {:noreply, new_socket}
  end

  def handle_event("knowledge_source", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SourceActions.open(socket, id)}

  def handle_event("knowledge_source_switch", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SourceActions.switch(socket, id)}

  def handle_event("knowledge_run_source", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SourceActions.run_now(socket, id)}

  def handle_event(
        "knowledge_clean",
        %{"id" => id},
        %{assigns: %{may: %{memory?: true}}} = socket
      )
      when is_binary(id),
      do: {:noreply, TidyActions.read(socket, id)}

  def handle_event("knowledge_do_clean", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, TidyActions.run(socket, id, :clean)}

  def handle_event("knowledge_undo_clean", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, TidyActions.run(socket, id, :undo_clean)}

  def handle_event("knowledge_remove_source", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SourceActions.ask_remove(socket, id)}

  def handle_event("knowledge_do_remove_source", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SourceActions.remove(socket, id)}

  # "Upload it with Capture" in Add a note: what was typed there is asked about first.
  def handle_event(
        "knowledge_note_capture",
        _params,
        %{assigns: %{may: %{write?: true}}} = socket
      ) do
    case Windows.dirty?(socket.assigns) do
      false ->
        {:noreply, socket |> Windows.close(@note_window) |> capture_file()}

      true ->
        body = gettext("What you typed in this window is lost.")

        {:noreply,
         Ask.discard(socket, body, &(&1 |> Windows.discard(@note_window) |> capture_file()))}
    end
  end

  def handle_event("knowledge_capture_busy", _params, socket),
    do: {:noreply, busy(socket, under_way(socket))}

  def handle_event("knowledge_capture_place", %{"place" => place, "id" => id}, socket)
      when place in ~w(workflow project personal site) do
    case under_way(socket) do
      %{id: ^id} = capture ->
        {:noreply, place(socket, capture, place)}

      _gone ->
        {:noreply, socket}
    end
  end

  def handle_event("knowledge_capture_again", _params, socket) do
    case socket.assigns.capture_kept do
      %{url: url, site_id: site_id} ->
        case Capture.start("link", %{url: url}, on_site(socket, site_id), site_id: site_id) do
          {:ok, capture} ->
            {:noreply,
             assign(socket,
               capture: AsyncResult.ok(capture),
               capture_error: nil,
               capture_kept: nil
             )}

          {:error, sentence} ->
            {:noreply, assign(socket, capture_error: sentence, capture_kept: nil)}
        end

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("knowledge_capture_remove", %{"id" => id}, socket) do
    case Capture.dismiss(id, socket.assigns.reader, site_id(socket)) do
      :ok -> {:noreply, socket}
      {:error, sentence} -> {:noreply, Toast.push(socket, :warn, sentence)}
    end
  end

  def handle_event("knowledge_capture_replace", %{"id" => id}, socket) do
    case under_way(socket) do
      %{id: ^id} = capture -> {:noreply, replace(socket, capture)}
      _gone -> {:noreply, socket}
    end
  end

  def handle_event("knowledge_capture_cancel", %{"id" => id}, socket) do
    case under_way(socket) do
      %{id: ^id} = capture -> {:noreply, cancel(socket, capture)}
      _gone -> {:noreply, socket}
    end
  end

  def handle_event("knowledge_share_" <> _step = event, params, socket),
    do: ShareActions.heard(socket, event, params)

  def handle_event("head_" <> key, params, socket),
    do: {:noreply, PageParts.handle(socket.assigns.header_parts, key, socket, params)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp toggled(socket, key, value),
    do: if(socket.assigns.filters[key] == value, do: nil, else: value)

  defp patch(socket, changes) do
    query = socket.assigns.filters |> Map.merge(changes) |> UrlNames.query()

    push_patch(socket,
      to:
        if(query == "",
          do: Routes.knowledge_path(),
          else: Routes.knowledge_path() <> "?" <> query
        )
    )
  end

  defp place(socket, capture, place) do
    placer = on_site(socket, capture.site_id)

    case Capture.place(capture, String.to_existing_atom(place), placer) do
      {:ok, placed} ->
        placed(socket, placed)

      {:error, :choose} ->
        socket
        |> assign(place_defaults: %{capture_id: capture.id, place: place}, placer: placer)
        |> update(:form_round, &(&1 + 1))
        |> Windows.open(@place_window)

      {:error, :answered} ->
        answered(socket)

      {:error, sentence} ->
        Toast.push(socket, :warn, sentence)
    end
  end

  defp replace(socket, capture) do
    case Capture.replace(capture, on_site(socket, capture.site_id)) do
      {:ok, replaced} ->
        socket
        |> answered()
        |> Toast.push(
          :info,
          gettext("The note has the new text. The one before is in its versions."),
          navigate: Routes.knowledge_note_path(replaced.note_id),
          link_label: gettext("Open it")
        )

      {:error, :answered} ->
        answered(socket)

      {:error, sentence} ->
        Toast.push(socket, :warn, sentence)
    end
  end

  defp cancel(socket, capture) do
    case Capture.cancel(capture, on_site(socket, capture.site_id)) do
      {:ok, cancelled} ->
        socket
        |> answered()
        |> Toast.push(
          :info,
          gettext("\"{$title}\" was not kept. Its note is archived.", title: cancelled.title),
          navigate: Routes.knowledge_note_path(cancelled.note_id),
          link_label: gettext("Open it")
        )

      {:error, :answered} ->
        answered(socket)

      {:error, sentence} ->
        Toast.push(socket, :warn, sentence)
    end
  end

  # A Save while a capture is under way, pressed or sent with Enter, says why nothing started (the
  # form refuses it on the server too, `CaptureForm.Save`).
  defp busy(socket, nil), do: socket

  defp busy(socket, %{state: :asking}),
    do: Toast.push(socket, :info, gettext("Pick where it belongs first."))

  defp busy(socket, _running),
    do: Toast.push(socket, :info, gettext("It is being captured. One moment."))

  # A capture placed or cancelled meanwhile (a second press, another tab) is not shown again,
  # and says nothing twice. Another of the person's still asking (a bot's, one an older page left)
  # is read next, so it can be placed in its turn.
  defp answered(socket) do
    socket
    |> assign(capture: AsyncResult.ok(nil), capture_error: nil, place_defaults: nil)
    |> new_capture_form()
    |> read_capture()
  end

  # A capture that found its place: the form starts over, and a toast says where it went.
  defp placed(socket, capture) do
    tone = if capture.place == :site or waits?(capture), do: :warn, else: :ok

    socket
    |> answered()
    |> Toast.push(tone, placed_text(capture))
  end

  defp waits?(capture), do: Ash.Resource.get_metadata(capture, :waits) == true

  defp placed_text(%{place: place, title: title, __metadata__: %{waits: true}})
       when place in [:workflow, :project],
       do:
         gettext(
           "\"{$title}\" was saved to the project. It looks private, so it waits for a person before search finds it.",
           title: title
         )

  defp placed_text(%{place: :workflow, title: title}),
    do: gettext("\"{$title}\" was saved to this workflow.", title: title)

  defp placed_text(%{place: :project, title: title}),
    do: gettext("\"{$title}\" was saved to the project.", title: title)

  defp placed_text(%{place: :site, title: title}),
    do:
      gettext(
        "\"{$title}\" is kept for you alone. It asks to be shared with everyone on this site.",
        title: title
      )

  defp placed_text(%{title: title}),
    do: gettext("\"{$title}\" is kept for you alone.", title: title)

  defp open_source_form(socket, source) do
    editor = if source, do: on_site(socket, source.site_id), else: socket.assigns.reader

    socket
    |> assign(source_editing: source && source.id, source_editor: editor)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(@source_window)
  end

  # The built-in system's size, read as its drawer opens: the page's numbers never wait on it.
  defp read_size(socket, %{linked: false, plugin: false}) do
    user = socket.assigns.reader
    site_id = site_id(socket)
    embedded = numbers_of(socket.assigns.numbers)[:embedded]
    Panel.read(socket, :drawer_size, fn -> {:ok, Numbers.size(user, site_id, embedded)} end)
  end

  defp read_size(socket, _drawer), do: socket

  defp numbers_of(%AsyncResult{ok?: true, result: %{pieces: pieces}}), do: pieces
  defp numbers_of(_numbers), do: %{}

  defp drawer_for("plugin"), do: :plugin
  defp drawer_for(key), do: Systems.get(key)

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :create, %KnowledgeMemory{} = memory}, socket) do
    new_socket =
      socket
      |> Windows.close(@memory_window)
      |> Toast.push(
        :ok,
        gettext("The memory \"{$name}\" was added. It is empty.", name: memory.name)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %KnowledgeNote{} = note}, socket) do
    reader = on_site(socket, note.site_id)
    request = note |> Ash.load!(:open_share_id, authorize?: false) |> NotePage.open_share(reader)

    new_socket =
      socket
      |> Windows.close(@note_window)
      |> added(note, request)
      |> patch(%{
        "mem" => nil,
        "scope" => nil,
        "by" => nil,
        "run" => nil,
        "kind" => nil,
        "per" => nil
      })

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, action, %KnowledgeSource{} = source}, socket) do
    sentence =
      case action do
        :create ->
          gettext("\"{$name}\" was added. It runs at its next time, or now with Run it now.",
            name: source.name
          )

        _edit ->
          gettext("\"{$name}\" was saved.", name: source.name)
      end

    new_socket =
      socket
      |> assign(source_editing: nil)
      |> Windows.close(@source_window)
      |> Toast.push(:ok, sentence)

    {:noreply, new_socket}
  end

  def handle_info({:site_picked, site_id}, socket),
    do:
      {:noreply,
       patch(socket, %{
         "site" => site_id,
         "mem" => nil,
         "by" => nil,
         "run" => nil,
         "per" => nil
       })}

  def handle_info({:toast_undo, {:knowledge_source_back, id}}, socket),
    do: {:noreply, SourceActions.bring_back(socket, id)}

  def handle_info({:form_saved, :create, %CaptureForm{kept: %{} = kept} = saved}, socket),
    do:
      {:noreply,
       assign(socket, capture_kept: kept, capture_error: nil, capture_source: saved.source)}

  def handle_info({:form_saved, :create, %CaptureForm{capture: capture} = saved}, socket) do
    new_socket =
      assign(socket,
        capture: AsyncResult.ok(capture),
        capture_error: nil,
        capture_kept: nil,
        capture_source: saved.source
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_failed, "knowledge-capture-form-" <> _round, _failure}, socket) do
    new_socket =
      socket
      |> assign(capture_error: nil, capture_kept: nil)
      |> busy(under_way(socket))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %CapturePlaceForm{capture: capture}}, socket),
    do: {:noreply, socket |> Windows.close(@place_window) |> placed(capture)}

  def handle_info({:form_cancelled, CapturePlaceForm}, socket),
    do: {:noreply, Windows.close(socket, @place_window)}

  def handle_info({:form_cancelled, resource}, socket)
      when resource in [KnowledgeMemory, KnowledgeNote] do
    window = if resource == KnowledgeMemory, do: @memory_window, else: @note_window
    {:noreply, Windows.close(socket, window)}
  end

  def handle_info({:form_cancelled, KnowledgeSource}, socket),
    do: {:noreply, socket |> assign(source_editing: nil) |> Windows.close(@source_window)}

  # A change of another site than the one the page shows.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:" <> _topic,
          payload: %{data: %{site_id: of}}
        },
        %{assigns: %{reader: %{site_id: site_id}}} = socket
      )
      when is_binary(site_id) and is_binary(of) and of != site_id,
      do: {:noreply, socket}

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:knowledge_source:" <> _rest,
          payload: %{data: %KnowledgeSource{} = source}
        },
        socket
      ),
      do: {:noreply, SourceActions.heard(socket, source)}

  # A step of a capture: the person's own shows at once, held or not; "Captured today" follows
  # it by itself.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:knowledge_capture:" <> _rest,
          payload: %{data: %KnowledgeCapture{} = capture}
        },
        socket
      ) do
    case capture.by_id == socket.assigns.reader.id do
      true -> {:noreply, captured(socket, capture, under_way(socket))}
      false -> {:noreply, socket}
    end
  end

  # A note archived or marked old leaves the hits a person still looks at: no search finds it now.
  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:knowledge_note:" <> _rest,
          payload: %{data: %KnowledgeNote{state: state, id: id}}
        } = message,
        socket
      )
      when state in [:archived, :old],
      do: {:noreply, socket |> no_hit(id) |> LivePage.heard_row(message, %{}, &read_soon/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:knowledge_" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_soon/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:eval_run:" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &read_evals/1)}

  def handle_info(:knowledge_note_changed, socket), do: {:noreply, read_soon(socket)}

  def handle_info(message, socket) do
    case ShareActions.handle_info(message, socket) do
      {:ok, new_socket} -> {:noreply, new_socket}
      :skip -> {:noreply, socket}
    end
  end

  defp no_hit(
         %{assigns: %{find: %{ok?: true, result: %{hits: hits} = found} = find}} = socket,
         id
       ) do
    left = Enum.reject(hits, &(&1.note_id == id))
    assign(socket, :find, %{find | result: %{found | hits: left}})
  end

  defp no_hit(socket, _id), do: socket

  defp captured(socket, %{state: state} = capture, _shown) when state in [:running, :asking] do
    socket
    |> assign(capture: AsyncResult.ok(capture), capture_error: nil)
    |> read_progress()
  end

  defp captured(socket, %{id: id, state: :failed} = capture, %{id: id}),
    do: assign(socket, capture: AsyncResult.ok(nil), capture_error: capture.failure)

  defp captured(socket, %{id: id, state: :saved}, %{id: id}),
    do:
      socket
      |> assign(capture: AsyncResult.ok(nil), capture_error: nil)
      |> new_capture_form()

  defp captured(socket, _capture, _shown), do: socket

  # Capture on File, in view. A Capture that holds something, or runs, stays as it is.
  defp capture_file(socket) do
    new_socket =
      case Windows.inline_dirty?(socket.assigns) or under_way(socket) != nil do
        true -> socket
        false -> socket |> assign(capture_source: "file", capture_kept: nil) |> new_capture_form()
      end

    MishkaAutomationWeb.Helpers.exec_js(new_socket, @capture, JS.focus(to: "#" <> @capture))
  end

  defp new_capture_form(%{assigns: %{capture_round: round}} = socket) do
    Leave.forget("knowledge-capture-form-#{round}")
    assign(socket, :capture_round, round + 1)
  end

  ## Drawing

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:context, %{
        actor: assigns.reader,
        site_id: assigns.reader.site_id,
        numbers: assigns.numbers,
        kinds: assigns.kinds,
        trail: assigns.trail,
        find: assigns.find,
        meaning?: Numbers.meaning?(assigns.reader.site_id, numbers_of(assigns.numbers)),
        filters: assigns.filters,
        memory_name: memory_name(assigns.kinds),
        memory: memory(assigns.kinds),
        tidying: assigns.tidying,
        memories_state: assigns.memories_state,
        notes_state: assigns.notes_state,
        may: assigns.may,
        live_held: assigns[:live_held],
        capture: assigns.capture,
        capture_error: assigns.capture_error,
        capture_kept: assigns.capture_kept,
        capture_round: assigns.capture_round,
        capture_source: assigns.capture_source
      })
      |> assign(:areas, Enum.group_by(assigns.sections, &area/1))

    ~H"""
    <div class="relative flex flex-col gap-4" data-testid="automation-knowledge-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <Components.page_head
        live_held={@live_held}
        title={gettext("Knowledge")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Library"), navigate: Routes.library_path()},
          %{label: gettext("Knowledge")}
        ]}
      >
        <:sub>
          {gettext(
            "Save a link, an article, a file or a chat message once. Later runs find it by meaning, inside the scope they are allowed to see."
          )}
        </:sub>
        <:actions>
          <.live_component
            :if={@every_site?}
            module={SitePick}
            id="knowledge-site"
            current_user={@person}
            chosen={@filters["site"] || "all"}
            told
            testid="knowledge-site"
          />
          <.evals_pill :if={@evals_on? and is_binary(@reader.site_id)} evals={@evals} />
          <.live_component
            :if={is_nil(@reader.site_id)}
            module={Pill}
            id="knowledge-evals"
            user={@reader}
            view={{:part, :knowledge}}
          />
          <Components.action_button
            :for={part <- @header_parts}
            :if={not read_only?(part, @context.memory)}
            variant={(Map.get(part, :tone) == :secondary && :secondary) || :primary}
            icon={part.icon}
            phx-click={"head_" <> part.key}
            class={[
              "max-[640px]:h-11 phx-click-loading:cursor-wait phx-click-loading:opacity-60",
              Map.get(part, :tone) == :secondary && "h-10!"
            ]}
            data-testid={"knowledge-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <.part_box :for={part <- Map.get(@areas, "top", [])} part={part} context={@context} />

      <div
        :if={Map.get(@areas, "pair", []) != []}
        class="grid grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)] items-stretch gap-4 max-[1100px]:grid-cols-1"
      >
        <div
          :for={part <- Map.get(@areas, "pair", [])}
          class={[
            "min-w-0 [&>div]:h-full",
            length(Map.get(@areas, "pair", [])) == 1 && "col-span-full"
          ]}
        >
          <.part_box part={part} context={@context} />
        </div>
      </div>

      <div class="grid grid-cols-[340px_minmax(0,1fr)] items-start gap-4 max-[1100px]:grid-cols-1">
        <div class="flex min-w-0 flex-col gap-4 max-[1100px]:order-2">
          <.part_box :for={part <- Map.get(@areas, "side", [])} part={part} context={@context} />
        </div>
        <div class="flex min-w-0 flex-col gap-4">
          <.part_box :for={part <- Map.get(@areas, "main", [])} part={part} context={@context} />
        </div>
      </div>

      <div class="grid grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] items-start gap-4 max-[1100px]:grid-cols-1">
        <div
          :for={part <- Map.get(@areas, "foot", [])}
          class={["min-w-0", length(Map.get(@areas, "foot", [])) == 1 && "col-span-full"]}
        >
          <.part_box part={part} context={@context} />
        </div>
      </div>

      <.part_box :for={part <- Map.get(@areas, "other", [])} part={part} context={@context} />

      <UIAdapter.window
        id={memory_window()}
        icon="book"
        title={gettext("Add a memory")}
        sub={gettext("A shelf of notes with its own readers and writers.")}
        request_close={Windows.ask_close(memory_window())}
        class="sm:w-[min(760px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@may.memory?}
          module={MishkaGervaz.Form.Web.Live}
          id={"knowledge-memory-form-#{@form_round}"}
          resource={KnowledgeMemory}
          current_user={@reader}
          defaults={site_default(@reader.site_id)}
          navigation={:free}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68] max-[640px]:hidden">
            {gettext(
              "An empty memory costs nothing. Steps and bots read it only after you pick it for them."
            )}
          </span>
          <.cancel id={memory_window()} testid="knowledge-memory-cancel" />
          <.save
            form={"knowledge-memory-form-#{@form_round}-form"}
            label={gettext("Add the memory")}
            busy={gettext("Adding…")}
            testid="knowledge-memory-save"
          />
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={note_window()}
        icon="book"
        title={gettext("Add a note")}
        sub={gettext("It is cut into pieces and indexed. Then runs can find it by its words.")}
        request_close={Windows.ask_close(note_window())}
        class="group/note sm:w-[min(760px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@may.write?}
          module={MishkaGervaz.Form.Web.Live}
          id={"knowledge-note-form-#{@form_round}"}
          resource={KnowledgeNote}
          current_user={@reader}
          defaults={note_defaults(@reader.site_id, @filters["mem"], @context.memory)}
          navigation={:free}
          submit={:external}
          notify_dirty
        />
        <p
          :if={@may.write? && CaptureForm.uploads?(@reader)}
          class="mt-3 hidden text-[12.5px] font-medium text-[#6f6d68] group-has-[[data-step=what]:not([hidden])_input[value=file]:checked]/note:block"
          data-testid="knowledge-note-upload"
        >
          {gettext("Is the file not in the media library yet?")}
          <button
            type="button"
            phx-click="knowledge_note_capture"
            class="cursor-pointer border-0 bg-transparent p-0 font-bold text-[#4f4bcc] hover:underline phx-click-loading:cursor-wait phx-click-loading:opacity-60"
            data-testid="knowledge-note-capture"
          >
            {gettext("Upload it with Capture")}
          </button>
        </p>
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68] max-[640px]:basis-full">
            {gettext("Sharing wider than the project asks a person first.")} {Words.share_reads()}
          </span>
          <.cancel id={note_window()} testid="knowledge-note-cancel" />
          <.save
            form={"knowledge-note-form-#{@form_round}-form"}
            label={gettext("Save the note")}
            busy={gettext("Saving…")}
            testid="knowledge-note-save"
          />
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={place_window()}
        icon="folder"
        title={gettext("Where does it belong?")}
        sub={gettext("Pick the project memory, and for this workflow the workflow.")}
        request_close={Windows.ask_close(place_window())}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@place_defaults}
          module={MishkaGervaz.Form.Web.Live}
          id={"knowledge-capture-place-form-#{@form_round}"}
          resource={CapturePlaceForm}
          current_user={@placer}
          defaults={@place_defaults}
          navigation={:free}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto"></span>
          <.cancel id={place_window()} testid="knowledge-capture-place-cancel" />
          <.save
            form={"knowledge-capture-place-form-#{@form_round}-form"}
            label={gettext("Save it there")}
            busy={gettext("Saving…")}
            testid="knowledge-capture-place-save"
          />
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={drawer_id()}
        title={drawer_title(@drawer)}
        sub={drawer_sub(@drawer)}
        icon="hero-circle-stack"
      >
        <.system_drawer
          :if={@drawer}
          drawer={@drawer}
          numbers={@numbers}
          size={@drawer_size}
          reader={@reader}
          memories={@drawer_memories}
          plugged={Enum.filter(Systems.all(), & &1.plugin)}
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(drawer_id())}
            data-testid="knowledge-system-close"
          >
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={built_in?(@drawer)}
            variant={:primary}
            navigate={Routes.settings_path("knowledge")}
            data-testid="knowledge-system-settings"
          >
            {gettext("Open its settings")}
          </Components.action_button>
        </:footer>
      </Windows.drawer>

      <ShareActions.windows
        window={@share_window}
        opened={@share_opened}
        round={@form_round}
        user={@reader}
      />

      <UIAdapter.window
        id={source_window()}
        icon="link"
        title={(@source_editing && gettext("Change the source")) || gettext("Add a source")}
        sub={
          gettext(
            "It brings notes in by itself, on its schedule, through the same steps as a note you add."
          )
        }
        request_close={Windows.ask_close(source_window())}
        class="sm:w-[min(760px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@may.write?}
          module={MishkaGervaz.Form.Web.Live}
          id={"knowledge-source-form-#{@form_round}"}
          resource={KnowledgeSource}
          current_user={@source_editor}
          record_id={@source_editing}
          defaults={site_default(@source_editor.site_id)}
          navigation={:free}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68] max-[640px]:hidden">
            {gettext("It follows robots.txt and reads one page a second.")}
          </span>
          <.cancel id={source_window()} testid="knowledge-source-cancel" />
          <.save
            form={"knowledge-source-form-#{@form_round}-form"}
            label={(@source_editing && gettext("Save the source")) || gettext("Add the source")}
            busy={gettext("Saving…")}
            testid="knowledge-source-save"
          />
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={SourceActions.drawer_id()}
        title={@source_drawer && @source_drawer.source.name}
        sub={@source_drawer && source_sub(@source_drawer.source)}
        icon="hero-globe-alt"
      >
        <SourceActions.drawer
          :if={@source_drawer}
          drawer={@source_drawer}
          settings?={@may.settings?}
          every_site?={is_nil(@reader.site_id)}
        />
        <:footer>
          <SourceActions.drawer_actions :if={@source_drawer} drawer={@source_drawer} />
        </:footer>
      </Windows.drawer>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp shown_memories, do: @shown_memories
  defp memory_window, do: @memory_window
  defp note_window, do: @note_window
  defp drawer_id, do: @drawer
  defp place_window, do: @place_window
  defp source_window, do: @source_window

  defp source_sub(%{kind: "crawl"}), do: gettext("A site it crawls")
  defp source_sub(%{kind: "feed"}), do: gettext("A feed it reads")
  defp source_sub(%{kind: "folder"}), do: gettext("A folder of files it reads")
  defp source_sub(_source), do: gettext("A source that captures by itself")

  defp area(%{area: area}) when area in ~w(top pair side main foot), do: area
  defp area(_part), do: "other"

  defp memory_name(%AsyncResult{ok?: true, result: %{memory_name: name}}), do: name
  defp memory_name(_kinds), do: nil

  defp memory(%AsyncResult{ok?: true, result: %{memory: memory}}), do: memory
  defp memory(_kinds), do: nil

  # What the save of "Add a note" says. One that opened a share request says so, and who decides.
  defp added(socket, %{state: :needs_approval, title: title}, nil) do
    Toast.push(
      socket,
      :warn,
      gettext("\"{$title}\" waits for a person before runs can read it.", title: title)
    )
  end

  defp added(socket, %{title: title}, nil) do
    Toast.push(
      socket,
      :ok,
      gettext("\"{$title}\" was saved. Search finds it in a moment.", title: title)
    )
  end

  defp added(socket, note, request) do
    Toast.push(socket, :warn, asks(note, request),
      navigate: Routes.knowledge_note_path(note.id, "sharing"),
      link_label: gettext("See it")
    )
  end

  defp asks(%{state: :needs_approval, title: title}, request) do
    gettext("\"{$title}\" waits for a person before runs can read it. {$person} decides.",
      title: title,
      person: Words.share_decider(request)
    )
  end

  defp asks(%{title: title}, request) do
    gettext(
      "\"{$title}\" was saved for you alone and asks to be shared with {$place}. {$person} decides.",
      title: title,
      place: Share.shared_with(request.to_scope),
      person: Words.share_decider(request)
    )
  end

  # A memory of a linked system keeps no notes: with one picked, Add a note is not offered.
  defp read_only?(%{key: "automation.knowledge.add_note"}, %{system: %{linked: true}}), do: true
  defp read_only?(_part, _memory), do: false

  # A form starts on the site the page shows; on All sites the person picks it in the form.
  defp site_default(nil), do: %{}
  defp site_default(site_id), do: %{site_id: site_id}

  # A new note starts in the memory the cards are kept to, when the person picked one, and so on its site.
  defp note_defaults(_site_id, memory_id, %{site_id: site_id}) when is_binary(memory_id),
    do: %{site_id: site_id, memory_id: memory_id}

  defp note_defaults(site_id, _memory_id, _memory), do: site_default(site_id)

  attr(:part, PageParts.Part, required: true)
  attr(:context, :map, required: true)

  defp part_box(assigns) do
    ~H"""
    <div class="min-w-0" data-testid={"knowledge-section-" <> @part.key}>
      <PageParts.part
        part={@part}
        id={"knowledge-part-" <> String.replace(@part.key, ".", "-")}
        context={@context}
      />
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:testid, :string, required: true)

  defp cancel(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={Windows.ask_close(@id)}
      data-testid={@testid}
      class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
    >
      {gettext("Cancel")}
    </button>
    """
  end

  attr(:form, :string, required: true)
  attr(:label, :string, required: true)
  attr(:busy, :string, required: true)
  attr(:testid, :string, required: true)

  defp save(assigns) do
    ~H"""
    <button
      type="submit"
      form={@form}
      data-testid={@testid}
      class={[
        "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
        Tailwind.working_class()
      ]}
    >
      <Tailwind.working label={@busy}>{@label}</Tailwind.working>
    </button>
    """
  end

  defp drawer_title(:plugin), do: gettext("Add a memory system")
  defp drawer_title(%{} = system), do: Systems.label(system)
  defp drawer_title(nil), do: ""

  defp drawer_sub(:plugin), do: gettext("A plugin point, not a setting")
  defp drawer_sub(%{linked: true}), do: gettext("Its published pages, read as a memory")
  defp drawer_sub(%{plugin: true}), do: gettext("A memory system a plugin added")
  defp drawer_sub(%{}), do: gettext("The memory system that comes with Automation")
  defp drawer_sub(nil), do: nil

  attr(:drawer, :any, required: true)
  attr(:numbers, AsyncResult, required: true)
  attr(:size, AsyncResult, default: AsyncResult.loading())
  attr(:reader, :map, default: nil)
  attr(:memories, :list, default: [])
  attr(:plugged, :list, default: [])

  defp system_drawer(%{drawer: :plugin} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="knowledge-system-drawer-plugin">
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("How it works")}</h3>
        <p class="mt-1 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "A plugin registers a memory system on the event \"automation:memory\". It answers four calls: keep pieces, search, read and forget. Everything on this page then works for it: scopes, sharing and the run record. The search hands it the reader's filter, which it applies before it ranks anything."
          )}
        </p>
      </section>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">
          {gettext("What a plugin developer writes")}
        </h3>
        <pre class={[
          "mt-1.5 overflow-x-auto rounded-xl bg-[#17161a] p-3.5 text-[11.5px] leading-[1.6] text-[#e8e6f8]",
          Components.mono_font()
        ]}>{plugin_code()}</pre>
      </section>
      <div
        class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-xs font-semibold text-[#5c5a54]"
        data-testid="knowledge-system-plugin-note"
      >
        {plugged_note(@plugged)}
      </div>
    </div>
    """
  end

  defp system_drawer(%{drawer: %{plugin: true}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="knowledge-system-drawer-store">
      <div class="flex flex-wrap gap-1.5">
        <span
          :if={length(@memories) < shown_memories()}
          class="rounded-[20px] bg-[#f2f1fc] px-2.5 py-[3px] text-[10.5px] font-bold text-[#4f4bcc]"
          data-testid="knowledge-system-notes"
        >
          {Words.notes(Enum.sum_by(@memories, &(&1.notes_count || 0)))}
        </span>
        <span class="rounded-[20px] bg-[#f2f1ec] px-2.5 py-[3px] text-[10.5px] font-bold text-[#5c5a54]">
          {Systems.store(@drawer)}
        </span>
      </div>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("What it is")}</h3>
        <p class="mt-1 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {Systems.about(@drawer)}
        </p>
        <p class="mt-1 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "A plugin keeps these notes' pieces there. The notes, their scopes, sharing and the run record stay here, and a search hands it the reader's filter before it ranks."
          )}
        </p>
      </section>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Used by")}</h3>
        <ul class="mt-2 flex list-none flex-col gap-2 p-0">
          <li
            :for={memory <- @memories}
            class="flex items-start gap-2.5"
            data-testid="knowledge-system-memory"
          >
            <span class="mt-[5px] size-2 flex-none rounded-full bg-[#1f9d6b]"></span>
            <span>
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {memory.name}
                <Components.site_label
                  :if={is_nil(@reader.site_id) && Words.site_name(memory.site_id)}
                  name={Words.site_name(memory.site_id)}
                  testid="knowledge-system-memory-site"
                />
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {Words.memory_kind_text(memory.kind)} · {Words.notes(memory.notes_count || 0)}
              </span>
            </span>
          </li>
          <li
            :if={length(@memories) == shown_memories()}
            class="text-[12px] font-medium text-[#6f6d68]"
            data-testid="knowledge-system-more-memories"
          >
            {gettext("These are the first {$count}, by name.", count: shown_memories())}
          </li>
          <li :if={@memories == []} class="text-[12px] font-medium text-[#6f6d68]">
            {gettext(
              "No memory of this site keeps its notes here yet. Pick it as the system of a new memory."
            )}
          </li>
        </ul>
      </section>
    </div>
    """
  end

  defp system_drawer(%{drawer: %{linked: true}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="knowledge-system-drawer-linked">
      <div class="flex flex-wrap gap-1.5">
        <span
          :if={length(@memories) < shown_memories()}
          class="rounded-[20px] bg-[#f2f1fc] px-2.5 py-[3px] text-[10.5px] font-bold text-[#4f4bcc]"
          data-testid="knowledge-system-pages"
        >
          {Words.pages(Enum.sum_by(@memories, &(&1.pages_count || 0)))}
        </span>
        <span class="rounded-[20px] bg-[#f2f1ec] px-2.5 py-[3px] text-[10.5px] font-bold text-[#5c5a54]">
          {gettext("read only")}
        </span>
      </div>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("What it is")}</h3>
        <p class="mt-1 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {gettext(
            "{$system} registers its published pages as a memory system. A step can search them like notes. Nothing is copied: the pages stay where they are, a search reads each one again as its reader, and a draft is never found.",
            system: Systems.label(@drawer)
          )}
        </p>
      </section>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Used by")}</h3>
        <ul class="mt-2 flex list-none flex-col gap-2 p-0">
          <li
            :for={memory <- @memories}
            class="flex items-start gap-2.5"
            data-testid="knowledge-system-memory"
          >
            <span class="mt-[5px] size-2 flex-none rounded-full bg-[#1f9d6b]"></span>
            <span>
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {memory.name}
                <Components.site_label
                  :if={is_nil(@reader.site_id) && Words.site_name(memory.site_id)}
                  name={Words.site_name(memory.site_id)}
                  testid="knowledge-system-memory-site"
                />
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {Words.memory_kind_text(memory.kind)} · {Words.pages(memory.pages_count)}
              </span>
            </span>
          </li>
          <li
            :if={length(@memories) == shown_memories()}
            class="text-[12px] font-medium text-[#6f6d68]"
            data-testid="knowledge-system-more-memories"
          >
            {gettext("These are the first {$count}, by name.", count: shown_memories())}
          </li>
          <li :if={@memories == []} class="text-[12px] font-medium text-[#6f6d68]">
            {gettext("No memory of this site reads it yet. Pick it as the system of a new memory.")}
          </li>
        </ul>
      </section>
      <.waiting reader={@reader} source={@drawer.key} />
    </div>
    """
  end

  defp system_drawer(assigns) do
    numbers = (assigns.numbers.ok? && assigns.numbers.result) || nil

    assigns =
      assign(assigns,
        numbers: numbers,
        models: numbers && Numbers.models(assigns.reader.site_id, numbers.pieces),
        bytes: assigns.size.ok? && assigns.size.result
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="knowledge-system-drawer-built-in">
      <div :if={@numbers} class="flex flex-wrap gap-1.5" data-testid="knowledge-system-chips">
        <span class="rounded-[20px] bg-[#eef1fb] px-[9px] py-[3px] text-[11px] font-bold text-[#3d55b8]">
          {gettext(".input {$n :number}\n.match $n\none {{1 note}}\n* {{{$n} notes}}",
            n: @numbers.notes.total
          )}
        </span>
        <span class="rounded-[20px] bg-[#f3f2ee] px-[9px] py-[3px] text-[11px] font-bold text-[#5c5a54]">
          {gettext(".input {$n :number}\n.match $n\none {{1 piece}}\n* {{{$n} pieces}}",
            n: @numbers.pieces.count
          )}
        </span>
      </div>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("How it keeps a note")}</h3>
        <ul class="mt-2 flex list-none flex-col gap-2 p-0">
          <li :for={{title, note} <- built_in_steps()} class="flex items-start gap-2.5">
            <span class="mt-[5px] size-2 flex-none rounded-full bg-[#1f9d6b]"></span>
            <span>
              <span class="block text-[12.5px] font-bold text-[#17161a]">{title}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">{note}</span>
            </span>
          </li>
        </ul>
      </section>
      <section :if={@numbers} data-testid="knowledge-system-numbers">
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Numbers")}</h3>
        <dl class="mt-2 grid grid-cols-[minmax(0,1fr)_auto] gap-x-4 gap-y-1.5 text-[12.5px]">
          <dt class="font-medium text-[#6f6d68]">{gettext("Model for embeddings")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]" data-testid="knowledge-system-model">
            {(@models == [] && gettext("none, search is by words")) || Enum.join(@models, ", ")}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Embedded")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]" data-testid="knowledge-system-embedded">
            {embedded_line(@numbers.pieces)}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Waiting to be embedded")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]" data-testid="knowledge-system-to-embed">
            {to_embed(@numbers.pieces)}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Usual search time")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]" data-testid="knowledge-system-usual">
            {usual_time(@numbers.searches.usual_ms)}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Size")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]" data-testid="knowledge-system-size">
            <span :if={@bytes}>{RuntimePreview.format_bytes(@bytes)}</span>
            <span :if={!@bytes} class="mk-skel inline-block h-3 w-12 rounded"></span>
          </dd>
        </dl>
        <Components.drawer_note
          :if={(@numbers.pieces[:failing] || 0) > 0}
          tone={:warn}
          testid="knowledge-system-failing"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{On 1 site nothing new is embedded now. Narrow the page to it to read why; the model is in Settings, under Knowledge.}}\n* {{On {$count} sites nothing new is embedded now. Narrow the page to one to read why; the model is in Settings, under Knowledge.}}",
            count: @numbers.pieces.failing
          )}
        </Components.drawer_note>
        <Components.drawer_note
          :if={@numbers.pieces[:failure]}
          tone={:warn}
          testid="knowledge-system-stopped"
        >
          {gettext(
            "Nothing new is embedded now: {$why} Until it is, a search may read the words alone. The model is in Settings, under Knowledge.",
            why: @numbers.pieces.failure
          )}
        </Components.drawer_note>
      </section>
      <.waiting reader={@reader} source="note" />
    </div>
    """
  end

  defp built_in?(%{linked: false, plugin: false}), do: true
  defp built_in?(_drawer), do: false

  defp embedded_line(%{embedded: nil}), do: gettext("none: no model is set in Settings")
  defp embedded_line(%{count: 0}), do: gettext("no piece yet")

  defp embedded_line(%{count: count, embedded: embedded}),
    do: gettext("{$percent}% of the pieces", percent: Numbers.percent(embedded, count))

  defp usual_time(nil), do: gettext("none timed yet")
  defp usual_time(ms), do: gettext("{$ms} ms", ms: ms)

  defp to_embed(%{embedded: nil}), do: gettext("nothing: search reads the words")

  defp to_embed(%{count: count, embedded: embedded}),
    do:
      gettext(".input {$n :number}\n.match $n\none {{1 piece}}\n* {{{$n} pieces}}",
        n: max(count - embedded, 0)
      )

  attr(:evals, AsyncResult, required: true)

  # "Evals: n of m pass": the newest finished run of the site's Knowledge suite, opening its page
  # (#242). Read off the first paint.
  defp evals_pill(assigns) do
    run = assigns.evals.ok? && assigns.evals.result

    assigns =
      assign(assigns,
        run: run,
        tone:
          cond do
            run in [nil, false] -> "border-[#ecebe6] bg-white text-[#5c5a54]"
            run.passed -> "border-[#cfe9db] bg-[#edf7f1] text-[#177a53]"
            true -> "border-[#f0e1b8] bg-[#fdf8ea] text-[#7a5200]"
          end
      )

    ~H"""
    <.link
      navigate={Routes.eval_suite_path("knowledge")}
      class={[
        "mk-b2 inline-flex h-10 items-center gap-1.5 rounded-[10px] border px-3 text-[12.5px] font-bold no-underline max-[640px]:h-11",
        @tone
      ]}
      data-testid="knowledge-evals"
      data-passing={@run && @run.passing}
      data-cases={@run && @run.cases}
    >
      <Components.glyph name="check" size={14} />
      <span :if={@evals.loading} class="mk-skel h-3 w-20 rounded"></span>
      <span :if={!@evals.loading && @run}>
        {gettext("Evals: {$passing} of {$cases} pass",
          passing: @run.passing,
          cases: @run.cases - @run.no_result
        )}
      </span>
      <span :if={!@evals.loading && !@run}>{gettext("Evals: not run yet")}</span>
    </.link>
    """
  end

  attr(:reader, :map, required: true)
  attr(:source, :string, required: true)

  # "Waiting or failed": the items of the system that wait for their index job or failed, with
  # Try again and Skip (`MishkaAutomation.KnowledgeItem`'s `:knowledge_waiting_items`).
  defp waiting(assigns) do
    ~H"""
    <section data-testid="knowledge-system-waiting">
      <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Waiting or failed")}</h3>
      <div class="mt-2">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"knowledge-waiting-" <> @source}
          resource={MishkaAutomation.KnowledgeItem}
          current_user={@reader}
          fixed_filters={%{system: @source}}
        />
      </div>
    </section>
    """
  end

  # The first 50 memories that read the system of the drawer, on the page's site or on every site, each
  # with its pages or its notes, as the person may read them. One query, when the drawer opens.
  defp linked_memories(reader, %{linked: true, key: key}),
    do: memories_on(reader, key, :pages_count)

  defp linked_memories(reader, %{plugin: true, key: key}),
    do: memories_on(reader, key, :notes_count)

  defp linked_memories(_reader, _drawer), do: []

  defp memories_on(reader, key, count) do
    KnowledgeMemory
    |> Scope.reading(reader, reader.site_id)
    |> Ash.Query.filter(system == ^key)
    |> Ash.Query.select([:id, :site_id, :name, :kind, :system])
    |> Ash.Query.load(count)
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@shown_memories)
    |> Ash.read!(page: false)
  end

  defp plugged_note([]),
    do:
      gettext(
        "No installed plugin adds a system yet. The built-in one is the one this site keeps notes in."
      )

  defp plugged_note(plugged),
    do:
      gettext("Installed through a plugin: {$systems}. Each one shows above as a chip.",
        systems: Enum.map_join(plugged, ", ", &Systems.label/1)
      )

  defp built_in_steps,
    do: [
      {gettext("The text is cut into pieces"),
       gettext("By its headings and paragraphs, with a little overlap")},
      {gettext("Each piece is kept with its words"),
       gettext("So a search finds it by the words in it, in its language")},
      {gettext("A search is filtered first"),
       gettext("By site, memory and scope, before it ranks anything")}
    ]

  defp plugin_code,
    do: """
    defmodule MyExtension.KnowledgeSystems do
      use MishkaInstaller.Event.Hook, event: "automation:memory"

      @impl true
      def call(%{modules: modules} = data),
        do: {:reply, %{data | modules: modules ++ [MyExtension.Knowledge.Qdrant]}}
    end

    defmodule MyExtension.Knowledge.Qdrant do
      use MishkaAutomation.Knowledge.System,
        key: "my_extension.qdrant",
        label: "Qdrant",
        store: "a Qdrant collection",
        summary: "Keeps pieces and vectors in a Qdrant collection per site."

      @impl true
      def keep(pieces, context), do: Qdrant.replace(context.item_id, pieces)

      # The reader's filter is applied before anything is ranked.
      @impl true
      def search(%{words: words, vector: vector, filter: filter, limit: limit}, context),
        do: Qdrant.query(context.site_id, words, vector, filter, limit)

      @impl true
      def read(item_ids, context), do: Qdrant.pieces(context.site_id, item_ids)

      @impl true
      def forget(item_ids, context), do: Qdrant.delete(context.site_id, item_ids)
    end

    defmodule MyExtension.QdrantSystemTest do
      use MishkaAutomation.Test.KnowledgeSystemCase, module: MyExtension.Knowledge.Qdrant
    end
    """
end
