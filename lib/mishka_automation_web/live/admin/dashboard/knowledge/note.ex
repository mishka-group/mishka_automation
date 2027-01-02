# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Note do
  @moduledoc """
  One note of Knowledge (#68, #234, design board Note) at
  `/admin/dashboard/automation/knowledge/notes/:id?tab=`: its state, kind and scope, four numbers,
  and the tabs Text, Versions, Used by runs and Sharing.

  Its tabs and head buttons are parts of `automation.knowledge.note`
  (`MishkaAutomation.Events.knowledge_note_page/0`) on `"dashboard:page_parts"`: Knowledge's own
  from `MishkaAutomation.Hooks.KnowledgePage`, and an extension adds its own the same way, given
  the note as `record` and `%{actor:, site_id:, record:, numbers:, blocks:}`.

    * Edit opens "Edit the note" (`MishkaAutomation.Knowledge.Page.NoteEditForm`): saving keeps a
      new version and marks the older one old ("Saved as version n."), and says its pieces are
      cut again only when its text changed. A note that moved on since the form opened (an
      edit in another tab) is refused on the form, which keeps what was written.
    * Move opens "Move the note to another memory" (`NoteMoveForm`); a wider memory asks a
      person instead, and the note stays.
    * Ask to share it wider opens its window, and a held note's banner says who kept it and that
      no search finds it yet, with Approve and Keep narrow for a person who may share notes
      (`MishkaAutomationWeb.Knowledge.ShareActions`, #235). While a request is open the pill says
      "Asks to be shared", and Sharing's history shows it with Take it back.
    * Mark it old and Archive ask first; their messages have Undo
      (`MishkaAutomationWeb.Knowledge.NoteActions`). Mark it fresh and Bring it back run at once.

  Each tab reads its own block when it opens (`MishkaAutomation.Knowledge.NotePage`, one read a
  block), off the first paint; the numbers read once. A site admin opens their site's notes, a
  master the site picked in the head (with All sites picked, they are asked to pick one).
  Another site's note or a wrong id reads as "not here"; so does a note a step here took out of
  the person's reach (Undo of a share), with that step's message still shown.

  Live: it follows the site's notes (`MishkaAutomation.Topics.knowledge/1`) and what moves a
  note's pieces (`MishkaAutomation.Topics.knowledge_pieces/1`); a change of the note (an edit here
  or in another tab, its pieces cut, a batch embedded) reads it, its numbers and its pieces again,
  once for a burst.

  ## Test ids

  `automation-knowledge-note-page`, `knowledge-note-head-<key>`, `knowledge-note-not-here`,
  `knowledge-note-pick-site`, `knowledge-note-state`, `knowledge-note-edit-window`,
  `knowledge-note-edit-save`, `knowledge-note-move-window`, `knowledge-note-move-save`,
  `knowledge-note-version-drawer`; the tabs' own in `MishkaAutomationWeb.Knowledge.NoteTabs`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.knowledge.note")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :note})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Knowledge.{NoteForm, NotePage, Share}
  alias MishkaAutomation.Knowledge.Page.{NoteEditForm, NoteMoveForm}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.{Components, RecordSite, Routes, UIAdapter}
  alias MishkaAutomationWeb.Knowledge.{NoteActions, NoteTabs, ShareActions, Words}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, PageParts, Panel, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.AsyncResult

  @page MishkaAutomation.Events.knowledge_note_page()
  @drawer "knowledge-note-version-drawer"
  @blocks %{"text" => :pieces, "versions" => :versions, "runs" => :reads, "sharing" => :sharing}
  @write_area [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = AccessPermissions.with_permissions(socket.assigns.current_user)

    new_socket =
      socket
      |> assign(page_title: gettext("Note"), id: id, params: %{}, tab: nil, reader: user)
      |> assign(window: nil, opened: nil, form_round: 0, version: nil, read: MapSet.new())
      |> assign(may_write?: AccessPermissions.match?(user, %{}, permissions: @write_area))
      |> assign(decides?: Share.may_share?(user))
      |> ShareActions.attach()
      |> assign(numbers: AsyncResult.loading())
      |> assign(Map.new(Map.values(@blocks), &{&1, AsyncResult.loading()}))
      |> Ask.attach()
      |> Windows.attach(start_over: :form_round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> load()
      |> MishkaAutomationWeb.Live.tables(&topics/1, &reload/1, halt: false)

    {:ok, new_socket}
  end

  @doc "What the page follows: the site's Knowledge and what moves a note's pieces."
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(site_id), do: Topics.knowledge(site_id) ++ Topics.knowledge_pieces(site_id)

  defp load(socket) do
    user = socket.assigns.reader

    case NotePage.note(user, socket.assigns.id) do
      {:ok, note} ->
        context = %{actor: user, site_id: note.site_id, record: note}

        socket
        |> assign(note: note, missing: nil, page_title: note.title, context: context)
        |> assign(share: NotePage.open_share(note, user))
        |> assign(tabs: PageParts.all(@page, :tab, context))
        |> assign(header_parts: PageParts.all(@page, :header_action, context))

      {:error, missing} ->
        socket
        |> assign(note: nil, missing: missing, tabs: [], header_parts: [], context: %{})
        |> assign(share: nil)
    end
  end

  # A change heard reads the note again, its numbers and the open tab's block.
  defp reload(socket) do
    socket
    |> load()
    |> assign(read: MapSet.new())
    |> read_numbers()
    |> read_block()
    |> refresh_pieces()
  end

  defp refresh_pieces(%{assigns: %{note: %{} = note}} = socket) do
    send_update(MishkaGervaz.Table.Web.Live,
      id: NoteTabs.pieces_table(note),
      gervaz_refresh: true
    )

    socket
  end

  defp refresh_pieces(socket), do: socket

  defp read_numbers(%{assigns: %{note: %{} = note, reader: user}} = socket) do
    case connected?(socket) do
      true -> Panel.read(socket, :numbers, fn -> NotePage.numbers(note, user) end)
      false -> socket
    end
  end

  defp read_numbers(socket), do: socket

  defp read_block(%{assigns: %{note: %{} = note, tab: %{key: key}, reader: user}} = socket) do
    block = Map.get(@blocks, key)

    case connected?(socket) and not is_nil(block) and not MapSet.member?(socket.assigns.read, key) do
      true ->
        socket
        |> update(:read, &MapSet.put(&1, key))
        |> Panel.read(block, fn -> apply(NotePage, block, [note, user]) end)

      false ->
        socket
    end
  end

  defp read_block(socket), do: socket

  @impl true
  def handle_params(params, _uri, socket) do
    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab"]))
      |> assign(tab: RecordPage.tab(socket.assigns.tabs, params))
      |> then(&if(&1.assigns.numbers.loading, do: read_numbers(&1), else: &1))
      |> read_block()

    {:noreply, new_socket}
  end

  ## Presses

  @impl true
  def handle_event("head_" <> key, params, socket) do
    new_socket =
      socket.assigns.header_parts
      |> PageParts.handle(key, socket, params)

    {:noreply, new_socket}
  end

  def handle_event("knowledge_do_old", params, %{assigns: %{note: %{}}} = socket),
    do: {:noreply, NoteActions.old(socket, trimmed(params["reason"]))}

  def handle_event("knowledge_do_archive", params, %{assigns: %{note: %{}}} = socket),
    do: {:noreply, NoteActions.archive(socket, trimmed(params["reason"]))}

  def handle_event("knowledge_only_me", _params, %{assigns: %{note: %{}}} = socket),
    do: {:noreply, NoteActions.only_me(socket)}

  def handle_event(
        "knowledge_keep_left_out",
        %{"index" => index},
        %{assigns: %{note: %{}, may_write?: true}} = socket
      )
      when is_integer(index),
      do: {:noreply, NoteActions.keep_left_out(socket, index)}

  def handle_event("knowledge_version", %{"number" => number}, socket) do
    version =
      socket.assigns.versions
      |> ok()
      |> then(&((&1 && &1.versions) || []))
      |> Enum.find(&(to_string(&1.number) == to_string(number)))

    new_socket =
      socket
      |> assign(version: version)
      |> Windows.open(@drawer, :drawer)

    {:noreply, new_socket}
  end

  def handle_event("knowledge_share_" <> _step = event, params, socket),
    do: ShareActions.heard(socket, event, params)

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp trimmed(nil), do: nil

  defp trimmed(text) do
    case String.trim(text) do
      "" -> nil
      kept -> kept
    end
  end

  ## What the page hears

  @impl true
  def handle_info(:knowledge_note_changed, socket), do: {:noreply, reload(socket)}

  def handle_info(
        {:toast_undo, {:knowledge_note_undo, action, id}},
        %{assigns: %{note: %{id: id}}} = socket
      ) do
    new_socket =
      case NoteActions.life(socket, action, %{}) do
        {:ok, note} ->
          socket |> reload() |> Toast.push(:ok, undone(action, note))

        {:error, _error} ->
          Toast.push(socket, :error, gettext("It could not be undone. Try again."))
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %NoteEditForm{note: note} = saved}, socket) do
    saved_text =
      case saved.text_changed do
        true ->
          gettext("Saved as version {$n}. Its pieces are being cut again.",
            n: note.version_number
          )

        false ->
          gettext("Saved as version {$n}.", n: note.version_number)
      end

    new_socket =
      socket
      |> Windows.close(NoteActions.edit_window())
      |> assign(window: nil)
      |> reload()
      |> Toast.push(:ok, saved_text)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %NoteMoveForm{moved: moved?, asked: asked?}}, socket) do
    new_socket =
      socket
      |> Windows.close(NoteActions.move_window())
      |> assign(window: nil)
      |> reload()

    name = socket.assigns.note.memory && socket.assigns.note.memory.name
    moved_to = new_socket.assigns.note && new_socket.assigns.note.memory

    text =
      case {moved?, asked?} do
        {true, _asked} ->
          gettext("Moved to \"{$memory}\".", memory: moved_to && moved_to.name)

        {false, true} ->
          gettext(
            "Asked. A wider memory changes what other runs read, so a person decides. It stays in \"{$memory}\" until then.",
            memory: name
          )

        {false, false} ->
          gettext("It stays in \"{$memory}\".", memory: name)
      end

    {:noreply, Toast.push(new_socket, :ok, text)}
  end

  def handle_info({:form_cancelled, resource}, socket)
      when resource in [NoteEditForm, NoteMoveForm] do
    window =
      if resource == NoteEditForm, do: NoteActions.edit_window(), else: NoteActions.move_window()

    {:noreply, socket |> Windows.close(window) |> assign(window: nil)}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:knowledge_" <> _rest} = message,
        socket
      ),
      do: {:noreply, LivePage.heard_row(socket, message, %{}, &reload/1)}

  def handle_info(message, socket) do
    case ShareActions.handle_info(message, socket) do
      {:ok, new_socket} -> {:noreply, new_socket}
      :skip -> {:noreply, socket}
    end
  end

  defp undone(:make_fresh, note), do: NoteActions.fresh_text(note)
  defp undone(:bring_back, _note), do: gettext("The note is back.")

  ## Drawing

  @impl true
  def render(%{note: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-knowledge-note-page">
      <Components.banner :if={@missing == :pick_site} tone={:info} testid="knowledge-note-pick-site">
        {gettext("A note is one site's. Pick its site in the head to open it.")}
      </Components.banner>
      <RecordPage.not_here
        :if={@missing == :not_here}
        title={gettext("This note is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext("It may belong to another site, or the address may be wrong.")
          )
        }
        back={gettext("Back to Knowledge")}
        navigate={Routes.knowledge_path()}
        testid="knowledge-note-not-here"
      />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  def render(assigns) do
    note = assigns.note

    assigns =
      assigns
      |> assign(:kind, Words.kind(note.kind))
      |> assign(:state, state_pill(note, assigns.share))
      |> assign(
        :tab_links,
        RecordPage.tab_links(
          assigns.tabs,
          note,
          Routes.knowledge_note_path(note.id),
          assigns.params
        )
      )
      |> assign(:part_context, part_context(assigns))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="automation-knowledge-note-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.frame
        title={@note.title}
        trail={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Knowledge"), navigate: Routes.knowledge_path()},
          %{label: gettext("Note")}
        ]}
        title_class={Components.serif_font()}
        testid="knowledge-note"
      >
        <:pill>
          <span
            class={[
              "inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold",
              @state.pill
            ]}
            data-testid="knowledge-note-state"
            data-state={@note.state}
          >
            <span class="size-[7px] rounded-full bg-current"></span>
            {@state.label}
          </span>
          <Components.chip testid="knowledge-note-kind">{@kind.label}</Components.chip>
          <Components.chip testid="knowledge-note-scope">{Words.scope_line(@note)}</Components.chip>
        </:pill>
        <:sub>
          {gettext("{$source} · kept {$day} by {$person}",
            source: Words.source(@note),
            day: Localized.date(@note.inserted_at, :MMMd, time_zone: SiteClock.zone(@note)),
            person: Words.kept_by(@note)
          )}
        </:sub>
        <:actions>
          <Components.action_button
            :for={part <- @header_parts}
            variant={:secondary}
            class={["h-10!", part.tone == :danger && "border-[#f0d5dc]! text-[#a23a52]!"]}
            icon={part.icon}
            phx-click={"head_" <> part.key}
            data-testid={"knowledge-note-head-" <> part.key}
          >
            {Gettext.dgettext(MishkaCmsCore.Gettext, "default", part.label)}
          </Components.action_button>
        </:actions>
        <NoteTabs.banner
          note={@note}
          share={@share}
          decides?={@decides?}
          mine?={@may_write? and NoteActions.mine?(@note, @reader)}
          may_ask?={Enum.any?(@header_parts, &(&1.key == "share"))}
        />
        <NoteTabs.lesson note={@note} share={@share} user={@reader} />
        <NoteTabs.tiles note={@note} numbers={@numbers} />
        <RecordPage.tabs tabs={@tab_links} tab={@tab && @tab.key} />
        <PageParts.part
          :if={@tab}
          part={@tab}
          id={"knowledge-note-tab-" <> @tab.key}
          record={@note}
          context={@part_context}
        />
      </RecordPage.frame>

      <.edit_window :if={@window == :edit} round={@form_round} user={@reader} note={@opened} />
      <.move_window :if={@window == :move} round={@form_round} user={@reader} note={@opened} />

      <Windows.drawer
        id="knowledge-note-version-drawer"
        title={(@version && gettext("v{$n}", n: @version.number)) || ""}
        sub={@note.title}
        icon="hero-clock"
      >
        <NoteTabs.version_drawer :if={@version} note={@note} version={@version} />
      </Windows.drawer>

      <ShareActions.windows
        window={@share_window}
        opened={@share_opened}
        round={@form_round}
        user={@reader}
      />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  # While a request is open the pill says so, as the board's "Asks to be shared".
  defp state_pill(%{state: state} = note, share) when state == :archived or is_nil(share),
    do: Words.state(note)

  defp state_pill(_note, _share),
    do: %{label: gettext("Asks to be shared"), pill: "bg-[#fdf3dc] text-[#8a5a00]", tone: :warn}

  defp part_context(assigns),
    do:
      Map.merge(assigns.context, %{
        numbers: assigns.numbers,
        may_write?: assigns.may_write?,
        decides?: assigns.decides?,
        may_ask?: Enum.any?(assigns.header_parts, &(&1.key == "share")),
        share: assigns.share,
        blocks: Map.new(Map.values(@blocks), &{&1, Map.fetch!(assigns, &1)})
      })

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:note, :map, required: true)

  defp edit_window(assigns) do
    note = assigns.note

    assigns =
      assign(assigns,
        form_id: "knowledge-note-edit-form-#{assigns.round}",
        resource: NoteEditForm,
        defaults: %{
          note_id: note.id,
          title: note.title,
          summary: note.summary,
          text: note.__metadata__[:text],
          tag_line: NoteForm.tag_line(note),
          old_after: "never",
          opened_version: note.version_number
        }
      )

    ~H"""
    <UIAdapter.window
      id="knowledge-note-edit-window"
      icon="edit"
      title={gettext("Edit the note")}
      sub={
        gettext(
          "Saving adds a new version. The old one is marked old and stays readable by past runs."
        )
      }
      request_close={Windows.ask_close("knowledge-note-edit-window")}
      class="sm:w-[min(700px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("knowledge-note-edit-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="knowledge-note-edit-save"
        >
          {gettext("Save a new version")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:note, :map, required: true)

  defp move_window(assigns) do
    assigns =
      assign(assigns,
        form_id: "knowledge-note-move-form-#{assigns.round}",
        resource: NoteMoveForm,
        defaults: %{note_id: assigns.note.id, memory_id: assigns.note.memory_id}
      )

    ~H"""
    <UIAdapter.window
      id="knowledge-note-move-window"
      icon="folder"
      title={gettext("Move the note to another memory")}
      sub={gettext("A memory is a shelf of notes with its own readers.")}
      request_close={Windows.ask_close("knowledge-note-move-window")}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("knowledge-note-move-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="knowledge-note-move-save"
        >
          {gettext("Move it")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp ok(%AsyncResult{ok?: true, result: result}), do: result
  defp ok(_async), do: nil
end
