# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.NoteActions do
  @moduledoc """
  What the head buttons of one note do (#234), each a `handle` of its part
  (`MishkaAutomation.Hooks.KnowledgePage.note_actions/0`) on the socket of
  `MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Note`, and the life steps they run
  (`life/3`), each as the person on the page so the note's policies decide:

    * Edit and Move open their window (`MishkaAutomation.Knowledge.Page.NoteEditForm`,
      `NoteMoveForm`), Ask to share it wider its own (`MishkaAutomationWeb.Knowledge.ShareActions`);
    * Mark it old asks first, a reason optional, and its message has Undo; Mark it fresh runs at
      once;
    * Archive asks first, a reason needed, and its message has Undo and Back to Knowledge; Bring
      it back runs at once.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3, update: 3]

  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias Ash.Error.Changes.StaleRecord
  alias AshStateMachine.Errors.NoMatchingTransition
  alias MishkaAutomation.Knowledge.{LeftOut, NotePage}
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  # Each life step's twin for a master on All sites.
  @master %{
    edit: :master_edit,
    make_old: :master_make_old,
    make_fresh: :master_make_fresh,
    archive: :master_archive,
    bring_back: :master_bring_back,
    keep_mine: :master_keep_mine
  }

  @edit_window "knowledge-note-edit-window"
  @move_window "knowledge-note-move-window"

  @doc "The window of \"Edit the note\"."
  @spec edit_window() :: String.t()
  def edit_window, do: @edit_window

  @doc "The window of \"Move the note to another memory\"."
  @spec move_window() :: String.t()
  def move_window, do: @move_window

  @doc "Opens \"Edit the note\" with the text of the note's current version (one read)."
  @spec edit(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit(socket, _params) do
    note = socket.assigns.note
    text = NotePage.text(note, socket.assigns.reader)

    socket
    |> open(:edit, @edit_window)
    |> assign(:opened, Ash.Resource.put_metadata(note, :text, text))
  end

  @doc "Opens \"Ask to share this note wider\" (#235, `MishkaAutomationWeb.Knowledge.ShareActions`)."
  @spec ask_share(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_share(socket, _params),
    do: MishkaAutomationWeb.Knowledge.ShareActions.open_ask(socket, socket.assigns.note)

  @doc "Opens \"Move the note to another memory\"."
  @spec move(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def move(socket, _params), do: open(socket, :move, @move_window)

  # The window keeps the note as it opened, so a change heard while it is open (another tab's
  # edit) leaves what the person writes, and the version it opened on, alone.
  defp open(socket, window, id) do
    socket
    |> assign(:window, window)
    |> assign(:opened, socket.assigns.note)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(id)
  end

  @doc "Asks \"Mark this note old?\", a reason optional; yes sends `knowledge_do_old`."
  @spec ask_old(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_old(%{assigns: %{note: note}} = socket, _params) do
    confirm = [
      title: gettext("Mark this note old?"),
      body:
        gettext(
          "Search stops returning it, and steps no longer read it. Past runs still show what they read. You can mark it fresh again."
        ),
      confirm_label: gettext("Mark it old"),
      reason: [label: gettext("Why"), placeholder: gettext("The prices changed")]
    ]

    Ask.ask(socket, confirm, note, "knowledge_do_old", %{"id" => note.id})
  end

  @doc "Asks \"Archive this note?\", a reason needed; yes sends `knowledge_do_archive`."
  @spec ask_archive(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_archive(%{assigns: %{note: note}} = socket, _params) do
    confirm = [
      title: gettext("Archive this note?"),
      body:
        gettext(
          "It leaves Knowledge and search. Run records that read it keep their copy. After 90 days it is deleted with its pieces."
        ),
      tone: :danger,
      confirm_label: gettext("Archive it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("It was saved by mistake"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, note, "knowledge_do_archive", %{"id" => note.id})
  end

  @doc "Marks the page's old note fresh again."
  @spec fresh(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def fresh(socket, _params), do: done(socket, life(socket, :make_fresh, %{}), &fresh_text/1)

  @doc "What \"Mark it fresh\" did to `note`: one nobody approved before it was old waits again."
  @spec fresh_text(map()) :: String.t()
  def fresh_text(%{state: :needs_approval}),
    do: gettext("It is no longer old. It waits for a person again.")

  def fresh_text(_note), do: gettext("It is fresh again. Search returns it.")

  @doc "Whether `note` is personal and `person`'s own: \"Only me\" is theirs to say."
  @spec mine?(map(), map()) :: boolean()
  def mine?(%{scope: :personal, owner_id: id}, %{id: id}), do: true
  def mine?(_note, _person), do: false

  @doc "\"Only me\" on a held note: its owner's own searches find it from now on, nobody else's."
  @spec only_me(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def only_me(socket),
    do:
      done(
        socket,
        life(socket, :keep_mine, %{}),
        gettext("It is kept for you alone. Your own searches find it in a moment.")
      )

  @doc "Puts the block at `index` of what the cleaners left out of the page's note back in its text: a new version."
  @spec keep_left_out(Phoenix.LiveView.Socket.t(), integer()) :: Phoenix.LiveView.Socket.t()
  def keep_left_out(%{assigns: %{note: %{current_version: version} = note}} = socket, index) do
    with %{text: text, left_out: [_one | _more] = left_out} <- version,
         {:ok, text, left_out} <- LeftOut.back(text, left_out, index) do
      input = %{
        text: text,
        what_changed: gettext("A part that was left out is back."),
        opened_version: note.version_number
      }

      done(
        socket,
        life(socket, :edit, input, %{left_out: left_out}),
        gettext("It is back in the text. Its pieces are being cut again.")
      )
    else
      _none -> socket
    end
  end

  @doc "Brings the page's archived note back, in the state it had."
  @spec bring_back(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def bring_back(socket, _params),
    do: done(socket, life(socket, :bring_back, %{}), gettext("The note is back."))

  @doc "Marks the page's note old with `why`; its message offers Undo."
  @spec old(Phoenix.LiveView.Socket.t(), String.t() | nil) :: Phoenix.LiveView.Socket.t()
  def old(socket, why),
    do:
      done(socket, life(socket, :make_old, %{why: why}), gettext("The note is marked old."),
        undo: {:knowledge_note_undo, :make_fresh, socket.assigns.note.id}
      )

  @doc "Archives the page's note with `why`; its message offers Undo and Back to Knowledge."
  @spec archive(Phoenix.LiveView.Socket.t(), String.t() | nil) :: Phoenix.LiveView.Socket.t()
  def archive(socket, why),
    do:
      done(socket, life(socket, :archive, %{why: why}), gettext("The note was archived."),
        tone: :warn,
        undo: {:knowledge_note_undo, :bring_back, socket.assigns.note.id},
        navigate: Routes.knowledge_path(),
        link_label: gettext("Back to Knowledge")
      )

  @doc """
  Runs the life step `action` (`:make_old`, `:make_fresh`, `:archive`, `:bring_back`, `:keep_mine`, `:edit`) on the
  page's note with `input` and the action's `context`, as the person on the page in the note's site (a master on All sites
  through the twin, with no tenant).
  """
  @spec life(Phoenix.LiveView.Socket.t(), atom(), map(), map()) ::
          {:ok, term()} | {:error, term()}
  def life(%{assigns: %{note: note, reader: user}}, action, input, context \\ %{}) do
    {name, tenant} =
      if is_nil(user.site_id),
        do: {@master[action], nil},
        else: {action, note.site_id}

    note = Ash.Resource.put_metadata(note, :tenant, tenant)

    case action do
      :archive ->
        note
        |> Ash.Changeset.for_destroy(name, input, actor: user, tenant: tenant)
        |> Ash.destroy(return_destroyed?: true)

      _update ->
        note
        |> Ash.Changeset.for_update(name, input, actor: user, tenant: tenant, context: context)
        |> Ash.update()
    end
  end

  defp done(socket, result, text, opts \\ []) do
    {tone, opts} = Keyword.pop(opts, :tone, :ok)

    case result do
      {:ok, %KnowledgeNote{} = note} ->
        send(self(), :knowledge_note_changed)
        Toast.push(socket, tone, (is_function(text) && text.(note)) || text, opts)

      {:error, error} ->
        not_done(socket, Ash.Error.to_error_class(error))
    end
  end

  # Another tab or person took the step, or another one, since the page read the note: the page
  # reads it again.
  defp not_done(socket, %{errors: [%moved{} | _]})
       when moved in [StaleRecord, NoMatchingTransition] do
    send(self(), :knowledge_note_changed)

    Toast.push(
      socket,
      :info,
      gettext("It was changed somewhere else before this. Nothing was done.")
    )
  end

  defp not_done(socket, error) do
    Logger.warning("[mishka_automation] a note's life step failed: " <> Raised.kinds(error))

    Toast.push(socket, :error, gettext("It could not be done. Try again."))
  end
end
