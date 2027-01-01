# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.ShareActions do
  @moduledoc """
  What the share buttons of Knowledge and of one note do (#235), on either page's socket, each as
  the person on the page, on the request's own site, so its policies and its card's audience decide:

    * Ask to share it wider opens "Ask to share this note wider"
      (`MishkaAutomation.Knowledge.Page.ShareAskForm`): "Asked. <person> decides. It shows on
      Knowledge under "Asking to be shared wider"." with See it;
    * Approve opens `Share "<note>"` (`MishkaAutomation.Knowledge.Page.ShareApproveForm`):
      `"<note>" is shared with <place>. Runs can read it from now on.` (of a note kept for its owner, that it is) with Undo;
    * Keep narrow asks first, with a reason it needs (an empty one keeps the window open), shown
      to the one who asked:
      `"<note>" stays <place>.` with Undo;
    * Take it back ends an open request at once: "The request was taken back."

  Undo takes an answer back for ten minutes (`KnowledgeShareRequest :undo`): the note goes back
  where the request found it and the request opens again, with a new card.

  A page attaches it with `attach/1`, draws `windows/1`, and hands it the events it does not
  know (`handle_event/3`, `knowledge_share_*`) and what it hears (`handle_info/2`).

  ## Test ids

  `knowledge-share-ask-window`, `knowledge-share-ask-save`, `knowledge-share-approve-window`,
  `knowledge-share-approve-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Knowledge.Page.{ShareApproveForm, ShareAskForm}
  alias MishkaAutomation.Knowledge.{Share, ShareForms}
  alias MishkaAutomation.{KnowledgeNote, KnowledgeShareRequest, Scope}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @ask_window "knowledge-share-ask-window"
  @approve_window "knowledge-share-approve-window"

  @doc "Gives the page what the share windows keep: which is open and what it opened on."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, share_window: nil, share_opened: nil)

  @doc "Opens \"Ask to share this note wider\" for `note`."
  @spec open_ask(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def open_ask(socket, note) do
    opened = %{note: note, options: ShareForms.ask_options(note)}
    open(socket, :ask, opened, @ask_window)
  end

  @doc "A page's answer to a share event: `handle_event/3`'s, and nothing for one it skips."
  @spec heard(Phoenix.LiveView.Socket.t(), String.t(), map()) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  def heard(socket, event, params) do
    case handle_event(event, params, socket) do
      {:ok, new_socket} -> {:noreply, new_socket}
      :skip -> {:noreply, socket}
    end
  end

  @doc """
  The page's events about a request, `id` its id: `knowledge_share_approve`,
  `knowledge_share_narrow`, `knowledge_share_do_narrow` (Keep narrow answered),
  `knowledge_share_take_back` and `knowledge_share_undo` (Undo of an answer on a note's Sharing).
  Answers `:skip` for any other.
  """
  @spec handle_event(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          {:ok, Phoenix.LiveView.Socket.t()} | :skip
  def handle_event("knowledge_share_approve", %{"id" => id}, socket),
    do: {:ok, with_request(socket, id, &open_approve/2)}

  def handle_event("knowledge_share_narrow", %{"id" => id}, socket),
    do: {:ok, with_request(socket, id, &ask_narrow/2)}

  def handle_event("knowledge_share_do_narrow", %{"id" => id} = params, socket),
    do: {:ok, with_request(socket, id, &narrow(&1, &2, trimmed(params["reason"])))}

  def handle_event("knowledge_share_take_back", %{"id" => id}, socket),
    do: {:ok, with_request(socket, id, &take_back/2)}

  def handle_event("knowledge_share_undo", %{"id" => id}, socket),
    do: {:ok, with_request(socket, id, &undo/2)}

  def handle_event(_event, _params, _socket), do: :skip

  @doc "What the page hears about the share windows and their Undo; `:skip` for anything else."
  @spec handle_info(term(), Phoenix.LiveView.Socket.t()) ::
          {:ok, Phoenix.LiveView.Socket.t()} | :skip
  def handle_info({:form_saved, :create, %ShareAskForm{request: request}}, socket) do
    request = Ash.load!(request, [:decider_text], authorize?: false)

    text =
      gettext(
        "Asked. {$person} decides. It shows on Knowledge under \"Asking to be shared wider\".",
        person: Words.share_decider(request)
      )

    new_socket =
      socket
      |> close(@ask_window)
      |> changed()
      |> Toast.push(:ok, text,
        navigate: Routes.knowledge_path() <> "#share",
        link_label: gettext("See it")
      )

    {:ok, new_socket}
  end

  def handle_info({:form_saved, :create, %ShareApproveForm{request: request}}, socket) do
    title = socket.assigns.share_opened.note.title

    new_socket =
      socket
      |> close(@approve_window)
      |> changed()
      |> Toast.push(:ok, shared_text(title, request.decided_scope),
        undo: {:knowledge_share_undo, request.id}
      )

    {:ok, new_socket}
  end

  def handle_info({:form_cancelled, resource}, socket)
      when resource in [ShareAskForm, ShareApproveForm] do
    window = if resource == ShareAskForm, do: @ask_window, else: @approve_window
    {:ok, close(socket, window)}
  end

  def handle_info({:toast_undo, {:knowledge_share_undo, id}}, socket),
    do: {:ok, with_request(socket, id, &undo/2)}

  def handle_info(_message, _socket), do: :skip

  ## Steps

  defp open_approve(socket, request) do
    case note(request) do
      {:ok, note} ->
        opened = %{
          request: request,
          note: note,
          options: ShareForms.approve_options(request, note)
        }

        open(socket, :approve, opened, @approve_window)

      :not_theirs ->
        Toast.push(socket, :error, gettext("This decision is not one you may answer."))

      _gone ->
        Toast.push(socket, :error, gettext("Its note is not here any more."))
    end
  end

  defp ask_narrow(socket, request) do
    title = Words.share_title(request)
    now = String.downcase(Words.share_now(request))

    confirm = [
      title: gettext("Keep \"{$title}\" narrow?", title: title),
      body:
        gettext(
          "It stays where it is: {$now}. Whoever asked is told, with your reason. They can ask again later.",
          now: now
        ),
      confirm_label: gettext("Keep it narrow"),
      reason: [
        label: gettext("Why (shown to the one who asked)"),
        placeholder: gettext("Only this workflow needs it"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, request, "knowledge_share_do_narrow", %{"id" => request.id})
  end

  defp narrow(socket, request, reason) do
    answer = %{"answer" => "rejected", "note" => reason || ""}
    now = String.downcase(Words.share_now(request))

    case ShareForms.answer(request, answer, reader(socket, request)) do
      {:ok, decided} ->
        socket
        |> changed()
        |> Toast.push(
          :info,
          gettext("\"{$title}\" stays {$now}.", title: Words.share_title(request), now: now),
          undo: {:knowledge_share_undo, decided.id}
        )

      {:error, error} ->
        failed(socket, error)
    end
  end

  defp take_back(socket, request) do
    case step(request, :take_back, reader(socket, request)) do
      {:ok, _request} ->
        socket |> changed() |> Toast.push(:info, gettext("The request was taken back."))

      {:error, error} ->
        failed(socket, error)
    end
  end

  defp undo(socket, request) do
    case step(request, :undo, reader(socket, request)) do
      {:ok, _request} ->
        socket
        |> changed()
        |> Toast.push(:ok, gettext("The answer was taken back. The request is open again."))

      {:error, error} ->
        failed(socket, error)
    end
  end

  defp step(request, action, actor), do: Scope.update(request, action, %{}, actor)

  # A master on All sites answers a request as its site's admin, as with that site picked.
  defp reader(socket, request), do: Scope.on_site(socket.assigns.reader, request.site_id)

  ## Reads

  defp with_request(socket, id, fun) do
    reader = socket.assigns.reader

    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        KnowledgeShareRequest
        |> Scope.reading(reader, reader.site_id)
        |> Ash.Query.filter(id == ^id)
        |> Ash.Query.load([
          :note_title,
          :decidable,
          :note_scope,
          :note_project_name,
          :to_memory_name,
          :decider_text
        ])
        |> Ash.read_one()
        |> case do
          {:ok, %KnowledgeShareRequest{} = request} -> fun.(socket, request)
          _none -> Toast.push(socket, :error, gettext("This request is not here any more."))
        end

      :error ->
        socket
    end
  end

  # The window says the note's title, so it opens for who may decide the request and nobody else.
  defp note(%{decidable: true} = request),
    do: Ash.get(KnowledgeNote, request.note_id, tenant: request.site_id, authorize?: false)

  defp note(_request), do: :not_theirs

  ## The socket

  defp open(socket, window, opened, id) do
    socket
    |> assign(:share_window, window)
    |> assign(:share_opened, opened)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(id)
  end

  defp close(socket, window) do
    socket
    |> Windows.close(window)
    |> assign(:share_window, nil)
  end

  # The page reads what it shows again; the lists follow by themselves (realtime).
  defp changed(socket) do
    send(self(), :knowledge_note_changed)
    socket
  end

  defp failed(socket, error) do
    message = MishkaAutomation.Knowledge.Capture.sentence(error)

    Logger.warning(
      "[mishka_automation] a share request step was refused: " <> Raised.kinds(error)
    )

    Toast.push(socket, :error, message)
  end

  defp trimmed(nil), do: nil

  defp trimmed(text) do
    case String.trim(text) do
      "" -> nil
      kept -> kept
    end
  end

  # The toast after Approve: a note kept for its owner is found by nobody new.
  defp shared_text(title, :personal),
    do: gettext("\"{$title}\" is kept for its owner alone.", title: title)

  defp shared_text(title, scope),
    do:
      gettext("\"{$title}\" is shared with {$place}. Runs can read it from now on.",
        title: title,
        place: Share.shared_with(scope)
      )

  ## Drawing

  @doc "The share windows of the page: the one open, if any."
  attr(:window, :atom, default: nil)
  attr(:opened, :map, default: nil)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  def windows(assigns) do
    assigns =
      case assigns.opened do
        %{note: %{site_id: site_id}} -> update(assigns, :user, &Scope.on_site(&1, site_id))
        _none -> assigns
      end

    ~H"""
    <.ask_window :if={@window == :ask} round={@round} user={@user} opened={@opened} />
    <.approve_window :if={@window == :approve} round={@round} user={@user} opened={@opened} />
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:opened, :map, required: true)

  defp ask_window(assigns) do
    note = assigns.opened.note
    options = assigns.opened.options

    assigns =
      assign(assigns,
        form_id: "knowledge-share-ask-form-#{assigns.round}",
        resource: ShareAskForm,
        wider?: options != [],
        defaults: %{
          note_id: note.id,
          site_id: note.site_id,
          to_scope: options |> List.first([]) |> Keyword.get(:value),
          share_options: options
        }
      )

    ~H"""
    <UIAdapter.window
      id="knowledge-share-ask-window"
      icon="users"
      title={gettext("Ask to share this note wider")}
      sub={
        gettext("Shared memory changes what other runs read, so a person decides.") <>
          " " <> Words.share_reads()
      }
      request_close={Windows.ask_close("knowledge-share-ask-window")}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@wider?}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <Components.banner :if={!@wider?} tone={:info} testid="knowledge-share-ask-site">
        {gettext("It is already shared with everyone on this site. A note cannot leave its site.")}
      </Components.banner>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close("knowledge-share-ask-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          :if={@wider?}
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Sending…")}
          data-testid="knowledge-share-ask-save"
        >
          {gettext("Ask")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:opened, :map, required: true)

  defp approve_window(assigns) do
    %{request: request, note: note, options: options} = assigns.opened

    assigns =
      assign(assigns,
        form_id: "knowledge-share-approve-form-#{assigns.round}",
        resource: ShareApproveForm,
        title: gettext("Share \"{$title}\"", title: note.title),
        defaults: %{
          request_id: request.id,
          to_scope: Atom.to_string(request.to_scope),
          again: "90",
          share_options: options
        }
      )

    ~H"""
    <UIAdapter.window
      id="knowledge-share-approve-window"
      icon="users"
      title={@title}
      sub={
        gettext("You decide how far it reaches. It can be narrower than what was asked, never wider.")
      }
      request_close={Windows.ask_close("knowledge-share-approve-window")}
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
        <Components.action_button phx-click={Windows.ask_close("knowledge-share-approve-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Sharing…")}
          data-testid="knowledge-share-approve-save"
        >
          {gettext("Approve")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
