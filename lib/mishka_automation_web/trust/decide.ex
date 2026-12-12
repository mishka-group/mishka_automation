# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Decide do
  @moduledoc """
  One request to go up, opened and answered (#168): the panel the Trust page's Requests and One
  workflow's Trust tab open when a request is pressed, and what its buttons do. Both pages attach
  it (`attach/2`), hand it their `"trust_*"` events (`handle_event/3`) and its messages
  (`handle_info/2`), and draw its drawer and windows (`windows/1`). The page's own work after an
  answer (its head read again) is the `after` function given to `attach/2`.

  The panel reads only the opened request, when it opens: the card and its workflow with what the
  gate measures (`MishkaAutomation.Wait :request_rows` kept to its id, two queries). It says:

    * **What we measured**: runs at this level, good runs in a row and failed runs in the last
      7 days, each against what the site's rule asks (`MishkaAutomationWeb.Trust.Request`);
    * **Your checklist**: only the checks this move needs (`MishkaAutomation.Trust.Checklist`),
      each with what was put on record, "Check it" (`MishkaAutomation.Trust.RecordForm`), "Set
      the date" (`MishkaAutomation.Trust.ExpiryForm`) and "Take it off" (the card's
      `:put_evidence`);
    * **Raise** (asks first, then the card's `:answer`, which raises the workflow until its end
      date, `MishkaAutomation.Resources.Changes.LevelAnswered`) and **Refuse** (asks why), each
      with **Undo** in its toast, which stays `MishkaAutomation.Workflow.Trust.undo_toast_ms/0`,
      only for the person who answered (the card's `:undo_level_answer`). Each answer of the page
      is kept by its card's id while it may be taken back, so every toast's Undo takes back its own
      answer, and History's Undo (`trust_undo_entry`) takes back the reader's newest answer on a
      workflow. Raise is turned off, with what is missing, until the request is ready; Raise
      anyway is the only raise then, for who may;
    * **Show details**, for experts: every number the gate measured, the site's exact rule and the
      text of every line of the gate (`MishkaAutomationWeb.Trust.Page.gate_lines/1`).

  When the opened request changes elsewhere (answered, put on record) the page hands its level
  card's broadcast to `heard/2`, which reads the panel again.

  ## Test ids

  `trust-request-panel`, `trust-measured` (each row `trust-measured-<key>` with `data-ok`),
  `trust-checklist` (each line `trust-check-<line>` with `data-done`, its buttons
  `trust-check-<line>-record` and `trust-check-<line>-off`), `trust-request-raise` (with
  `data-ready`), `trust-request-raise-anyway` (a master or the site's owner, when a check is
  missing), `trust-request-refuse`, `trust-request-panel-expires`, `trust-details-toggle`, `trust-details`, `trust-record-save`, and while it reads
  or when it could not, `trust-request-loading`, `trust-request-error` and `trust-request-retry`.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :answered]` after a person raises or refuses, as the
      Decisions page sends it, with the metadata `:wait_id`, `:kind` (`"approved"`,
      `"rejected"`) and `:user_id`; measurement `:count` (`1`).
    * `[:mishka_cms, :automation_card, :undone]` after a person takes their answer back, with
      the same metadata (`:kind` the answer taken back); measurement `:count` (`1`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [connected?: 1]

  require Ash.Query

  alias MishkaAutomation.Decisions.CardForm
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{Scope, Wait}
  alias MishkaAutomation.Trust.{ExpiryForm, RecordForm}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Trust.{Page, Request, When}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.AsyncResult

  @drawer "trust-request-drawer"
  @record "trust-record-window"
  @expiry "trust-expiry-window"
  @answered [:mishka_cms, :automation_card, :answered]
  @undone [:mishka_cms, :automation_card, :undone]

  @doc "The telemetry event of an answer, see the moduledoc."
  @spec answered_event() :: [atom()]
  def answered_event, do: @answered

  @doc "The telemetry event of an answer taken back, see the moduledoc."
  @spec undone_event() :: [atom()]
  def undone_event, do: @undone

  @doc "The id of the request's drawer."
  @spec drawer_id() :: String.t()
  def drawer_id, do: @drawer

  @doc """
  Readies the socket for a request's panel: `after` (`fn socket -> socket end`) runs after an
  answer, an undo or a check put on record, for the page's own reads.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), keyword()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, opts \\ []) do
    assign(socket,
      trust_request: AsyncResult.loading(),
      trust_open_id: nil,
      trust_form: nil,
      trust_round: 0,
      trust_answered: %{},
      trust_after: Keyword.get(opts, :after, & &1)
    )
  end

  ## Opening

  @doc "Opens the panel of the request `id`, reading it."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, id) do
    socket
    |> assign(trust_open_id: id, trust_request: AsyncResult.loading())
    |> read_panel()
    |> Windows.open(@drawer, :drawer)
  end

  defp read_panel(%{assigns: %{trust_open_id: id, current_user: user}} = socket)
       when is_binary(id) do
    case connected?(socket) do
      true ->
        MishkaGervaz.Messages.assign_async(socket, :trust_request, fn -> shown(id, user) end)

      false ->
        socket
    end
  end

  defp read_panel(socket), do: socket

  defp shown(id, user) do
    case read(id, user) do
      {:ok, shown} -> {:ok, %{trust_request: shown}}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The request `id` as `user` reads it for its panel: `%{card:, summary:}`, or `{:error, :gone}`
  when it is answered or not theirs to read. Two queries.
  """
  @spec read(String.t(), map()) :: {:ok, map()} | {:error, :gone | term()}
  def read(id, user) do
    opts = Reads.reader(user)

    Wait
    |> Ash.Query.for_read(Scope.action(user, :request_rows), %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(site_load(user))
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{} = card} -> {:ok, %{card: card, summary: Request.summary(card)}}
      {:ok, nil} -> {:error, :gone}
      {:error, error} -> {:error, error}
    end
  end

  defp site_load(%{site_id: nil}), do: [:site]
  defp site_load(_user), do: []

  @doc """
  What the page hears of a level card: when it is the opened request, the panel reads it again.
  Anything else is left alone.
  """
  @spec heard(Phoenix.LiveView.Socket.t(), term()) :: Phoenix.LiveView.Socket.t()
  def heard(%{assigns: %{trust_open_id: id}} = socket, %{data: %{id: id}}) when is_binary(id),
    do: read_panel(socket)

  def heard(socket, _payload), do: socket

  ## Events

  @doc "The `\"trust_*\"` events of the panel, handed on by the page."
  @spec handle_event(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  def handle_event("trust_open", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, open(socket, id)}

  def handle_event("trust_retry", _params, socket) do
    new_socket =
      socket
      |> assign(:trust_request, AsyncResult.loading())
      |> read_panel()

    {:noreply, new_socket}
  end

  def handle_event("trust_undo_entry", %{"workflow" => workflow_id} = params, socket)
      when is_binary(workflow_id) do
    user = socket.assigns.current_user

    new_socket =
      case answered_card(user, workflow_id, params["site"]) do
        %Wait{} = card -> take_back(socket, card, %{name: card.workflow.name, from: from(card)})
        nil -> Toast.push(socket, :warn, gettext("It is too late to take this back."))
      end

    {:noreply, new_socket}
  end

  def handle_event("trust_raise", _params, socket) do
    new_socket =
      case shown(socket) do
        %{summary: %{ready?: true} = request} -> ask_raise(socket, request)
        %{summary: request} -> Toast.push(socket, :warn, not_ready(request), ms: 7000)
        nil -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("trust_raise_anyway", _params, socket) do
    new_socket =
      case {shown(socket), Trust.raiser?(socket.assigns.current_user)} do
        {%{summary: %{ready?: false} = request}, true} -> ask_raise_anyway(socket, request)
        {%{summary: request}, _may} -> Toast.push(socket, :warn, not_ready(request), ms: 7000)
        {nil, _may} -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("trust_refuse", _params, socket) do
    new_socket =
      case shown(socket) do
        %{summary: request} -> ask_refuse(socket, request)
        nil -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("trust_do_raise", %{"id" => id} = params, socket) do
    new_socket =
      answer(socket, id, %{"answer" => "approved"}, anyway(params), fn request ->
        gettext(~s("%{name}" is at level %{n} until %{day}.),
          name: request.name,
          n: request.to,
          day: Page.day(request.ends)
        )
      end)

    {:noreply, new_socket}
  end

  def handle_event("trust_do_refuse", %{"id" => id} = params, socket) do
    answer = %{"answer" => "rejected", "note" => params["reason"] || "", "reason_kind" => "other"}

    new_socket =
      answer(socket, id, answer, %{}, fn request ->
        gettext(~s(Refused. "%{name}" stays at level %{n}.), name: request.name, n: request.from)
      end)

    {:noreply, new_socket}
  end

  def handle_event("trust_record", %{"line" => line}, socket) do
    new_socket =
      case shown(socket) do
        %{} = shown ->
          socket
          |> assign(:trust_form, record_form(socket.assigns.current_user, shown, line))
          |> update(:trust_round, &(&1 + 1))
          |> Windows.open(form_id(line))

        nil ->
          socket
      end

    {:noreply, new_socket}
  end

  def handle_event("trust_take_off", %{"line" => line}, socket) do
    user = socket.assigns.current_user

    new_socket =
      with %{summary: request} <- shown(socket),
           {:ok, card} <- Trust.request(request.id, user),
           {:ok, _put} <- Scope.update(card, :put_evidence, %{line: line, off: true}, user) do
        socket
        |> Toast.push(:warn, gettext(~s("%{name}" is off the record.), name: name(line)))
        |> read_panel()
        |> socket.assigns.trust_after.()
      else
        nil -> socket
        {:error, error} -> Toast.push(socket, :error, refusal(error))
      end

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp shown(%{assigns: %{trust_request: %AsyncResult{ok?: true, result: %{} = shown}}}),
    do: shown

  defp shown(_socket), do: nil

  defp ask_raise(socket, request) do
    confirm = [
      title: gettext(~s(Raise "%{name}" to level %{n}?), name: request.name, n: request.to),
      body:
        gettext(
          "It is written to the history with your name and what was measured. The raise ends on %{day}; then it goes back to level %{from} until someone looks at it again.",
          day: Page.day(request.ends),
          from: request.from
        ),
      tone: :info,
      confirm_label: gettext("Raise it")
    ]

    Ask.ask(socket, confirm, request, "trust_do_raise", %{"id" => request.id})
  end

  defp ask_raise_anyway(socket, request) do
    confirm = [
      title:
        gettext(~s(Raise "%{name}" to level %{n} without full evidence?),
          name: request.name,
          n: request.to
        ),
      body:
        gettext(
          "Not on record yet: %{lines}. The history keeps your reason and these lines. The raise ends on %{day}.",
          lines: Enum.map_join(request.missing, ", ", &name/1),
          day: Page.day(request.ends)
        ),
      tone: :danger,
      confirm_label: gettext("Raise anyway"),
      reason: [
        label: gettext("Why it goes up anyway (kept in the history)"),
        placeholder: gettext("A person watches every run this week"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, request, "trust_do_raise", %{"id" => request.id})
  end

  defp anyway(%{"reason" => reason}) when is_binary(reason) do
    case String.trim(reason) do
      "" -> %{}
      text -> %{anyway: String.slice(text, 0, 500)}
    end
  end

  defp anyway(_params), do: %{}

  defp ask_refuse(socket, request) do
    confirm = [
      title: gettext(~s(Refuse the raise of "%{name}"?), name: request.name),
      body:
        gettext(
          "It stays at level %{from}. %{who} sees your reason and can ask again when the evidence is better.",
          from: request.from,
          who: request.asked_by
        ),
      tone: :danger,
      confirm_label: gettext("Refuse it"),
      reason: [
        label: gettext("Why (shown to %{who} and kept in the history)", who: request.asked_by),
        placeholder: gettext("The undo was never tried since the template changed"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, request, "trust_do_refuse", %{"id" => request.id})
  end

  defp not_ready(%{status: {:checks, _count}, checks: checks}) do
    missing = for %{done?: false, name: name} <- checks, do: name
    gettext("Check these first: %{lines}.", lines: Enum.join(missing, ", "))
  end

  defp not_ready(%{status: status}),
    do: gettext("It is not ready yet: %{status}.", status: Request.status_text(status))

  defp answer(socket, id, answer, extra, said) do
    user = socket.assigns.current_user

    with %{summary: request} <- shown(socket),
         {:ok, card} <- Trust.request(id, user),
         {:ok, done} <- Scope.update(card, :answer, Map.put(extra, :answer, answer), user) do
      :telemetry.execute(@answered, %{count: 1}, %{
        wait_id: done.id,
        kind: answer["answer"],
        user_id: user.id
      })

      socket
      |> update(:trust_answered, &keep_answered(&1, done, request))
      |> assign(:trust_open_id, nil)
      |> Windows.close(@drawer)
      |> Toast.push(:ok, said.(request),
        undo: {:trust_undo, done.id},
        ms: Trust.undo_toast_ms()
      )
      |> socket.assigns.trust_after.()
    else
      nil -> Toast.push(socket, :warn, gettext("This request is answered already."))
      {:error, error} -> Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  ## Messages

  @doc """
  The page's messages the panel answers: an Undo pressed in a toast (`{:toast_undo,
  {:trust_undo, id}}`), and a check form saved or cancelled. Anything else is `:cont`.
  """
  @spec handle_info(term(), Phoenix.LiveView.Socket.t()) ::
          {:halt, Phoenix.LiveView.Socket.t()} | {:cont, Phoenix.LiveView.Socket.t()}
  def handle_info({:toast_undo, {:trust_undo, id}}, socket) do
    new_socket =
      case Map.get(socket.assigns.trust_answered, id) do
        %{card: card, request: request} -> take_back(socket, card, request)
        nil -> Toast.push(socket, :warn, gettext("It is too late to take this back."))
      end

    {:halt, new_socket}
  end

  def handle_info({:form_saved, :create, %form{}}, %{assigns: %{trust_form: %{} = open}} = socket)
      when form in [RecordForm, ExpiryForm] do
    new_socket =
      socket
      |> Windows.close(open.id)
      |> assign(:trust_form, nil)
      |> Toast.push(:ok, gettext(~s("%{name}" is on record.), name: name(open.line)))
      |> read_panel()
      |> socket.assigns.trust_after.()

    {:halt, new_socket}
  end

  def handle_info({:form_cancelled, form}, socket) when form in [RecordForm, ExpiryForm] do
    id = (socket.assigns.trust_form && socket.assigns.trust_form.id) || @record

    new_socket =
      socket
      |> Windows.close(id)
      |> assign(:trust_form, nil)

    {:halt, new_socket}
  end

  def handle_info(_message, socket), do: {:cont, socket}

  defp take_back(socket, card, request) do
    user = socket.assigns.current_user

    case Scope.update(card, :undo_level_answer, %{}, user) do
      {:ok, _open} ->
        :telemetry.execute(@undone, %{count: 1}, %{
          wait_id: card.id,
          kind: to_string(card.answer_kind),
          user_id: user.id
        })

        socket
        |> update(:trust_answered, &Map.delete(&1, card.id))
        |> Toast.push(:info, undone(card.answer_kind, request))
        |> socket.assigns.trust_after.()

      {:error, error} ->
        Toast.push(socket, :error, refusal(error), ms: 8000)
    end
  end

  # The answers of this page's person, by card id, while their Undo may still land: each toast's
  # Undo takes back its own answer, not only the latest.
  defp keep_answered(answered, card, request) do
    now = DateTime.utc_now()

    answered
    |> Map.reject(fn {_id, kept} ->
      DateTime.diff(now, kept.at, :second) > Trust.undo_seconds()
    end)
    |> Map.put(card.id, %{card: card, request: request, at: now})
  end

  # The newest answer `user` gave on a request of `workflow_id` while it may still be taken back,
  # for History's Undo: only their own, so the read needs no policy of its own.
  defp answered_card(user, workflow_id, site_id) do
    since = DateTime.add(DateTime.utc_now(), -Trust.undo_seconds(), :second)

    Wait
    |> Ash.Query.filter(
      workflow_id == ^workflow_id and purpose == :level and state == :answered and
        answered_by_id == ^user.id and answered_at >= ^since
    )
    |> Ash.Query.sort(answered_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.load(:workflow)
    |> Ash.read_one(tenant: user.site_id || site_id, authorize?: false)
    |> case do
      {:ok, card} -> card
      {:error, _error} -> nil
    end
  end

  defp from(%{decision: %{"from" => from}}), do: from
  defp from(card), do: card.workflow && card.workflow.level

  defp undone(:approved, request),
    do:
      gettext(~s(Taken back. "%{name}" is at level %{n} again, and its request is open.),
        name: request.name,
        n: request.from
      )

  defp undone(_rejected, request),
    do: gettext(~s(Taken back. The request of "%{name}" is open again.), name: request.name)

  defp refusal(error) do
    case CardForm.refused(error, RecordForm) do
      [%{message: message} | _rest] when is_binary(message) -> message
      _none -> gettext("It could not be done.")
    end
  end

  defp form_id("expiry"), do: @expiry
  defp form_id(_line), do: @record

  defp record_form(_user, %{summary: request}, "expiry") do
    defaults = %{card_id: request.id, until: nil, days: ExpiryForm.days()}
    %{id: @expiry, line: "expiry", request: request, defaults: defaults}
  end

  defp record_form(user, %{card: card, summary: request}, line) do
    people =
      for person <- people(user, card, request.to),
          do: {MishkaAutomation.People.display(person), person.id}

    defaults = %{card_id: request.id, line: line, by_id: user.id, people: people}
    %{id: @record, line: line, request: request, defaults: defaults}
  end

  defp people(user, card, to) do
    project_id = card.workflow && card.workflow.project_id
    raisers = Trust.raisers(card.site_id, project_id, to)
    [user | Enum.reject(raisers, &(&1.id == user.id))]
  end

  defp name(line), do: MishkaAutomation.Trust.Checklist.name(line)

  ## Drawing

  @doc """
  The request's drawer and its check windows, drawn once by each page that attaches the panel.
  """
  attr(:request, :any, required: true, doc: "the `AsyncResult` of the opened request")
  attr(:form, :map, default: nil)
  attr(:round, :integer, default: 0)
  attr(:user, :map, required: true)

  def windows(assigns) do
    ~H"""
    <Windows.drawer
      id={drawer_id()}
      title={gettext("A request to go up")}
      sub={gettext("Read what was measured, check what is needed, then decide.")}
      icon="trend"
      tone={:info}
      ui={UIAdapter}
    >
      <.async_result :let={shown} assign={@request}>
        <:loading>
          <div class="flex flex-col gap-2 py-2" aria-busy="true" data-testid="trust-request-loading">
            <div :for={_ <- 1..5} class="h-[38px] animate-pulse rounded-[10px] bg-[#f2f1ec]"></div>
          </div>
        </:loading>
        <:failed :let={_reason}>
          <div
            role="alert"
            class="flex flex-col items-center gap-3 px-6 py-8 text-center"
            data-testid="trust-request-error"
          >
            <p class="m-0 text-[13px] font-semibold text-[#a23a52]">
              {gettext("This request could not be read. It may be answered already.")}
            </p>
            <button
              type="button"
              phx-click="trust_retry"
              class="h-9 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f]"
              data-testid="trust-request-retry"
            >
              {gettext("Try again")}
            </button>
          </div>
        </:failed>
        <.panel_body card={shown.card} request={shown.summary} user={@user} />
      </.async_result>
      <:actions>
        <.actions request={@request} user={@user} />
      </:actions>
    </Windows.drawer>
    <.record_window :if={@form} form={@form} round={@round} user={@user} />
    """
  end

  attr(:request, :any, required: true)
  attr(:user, :map, required: true)

  defp actions(%{request: %AsyncResult{ok?: true, result: %{summary: request}}} = assigns) do
    assigns = assign(assigns, shown: request, anyway?: Trust.raiser?(assigns.user))

    ~H"""
    <Components.action_button phx-click="trust_refuse" data-testid="trust-request-refuse">
      {gettext("Refuse")}
    </Components.action_button>
    <Components.action_button
      :if={!@shown.ready? and @anyway?}
      variant={:danger}
      phx-click="trust_raise_anyway"
      data-testid="trust-request-raise-anyway"
    >
      {gettext("Raise anyway, with a reason")}
    </Components.action_button>
    <Components.action_button
      variant={:primary}
      phx-click="trust_raise"
      disabled={!@shown.ready?}
      title={!@shown.ready? && not_ready(@shown)}
      data-testid="trust-request-raise"
      data-ready={to_string(@shown.ready?)}
    >
      {gettext("Raise to level %{n}", n: @shown.to)}
    </Components.action_button>
    """
  end

  defp actions(assigns) do
    ~H"""
    <Components.action_button phx-click={Windows.ask_close(drawer_id())}>
      {gettext("Close")}
    </Components.action_button>
    """
  end

  @doc "The panel of one request: what we measured, your checklist and Show details."
  attr(:card, :map, required: true)
  attr(:request, :map, required: true)
  attr(:user, :map, required: true)

  def panel_body(assigns) do
    assigns =
      assign(assigns,
        measured: measured(assigns.request),
        details_id: "trust-details-#{assigns.request.id}"
      )

    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="trust-request-panel">
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <.link
            :if={@request.workflow_id}
            navigate={Routes.workflow_path(@request.workflow_id, "trust")}
            class={[
              "block truncate text-base font-semibold text-[#17161a] no-underline",
              Components.space_font()
            ]}
            data-testid="trust-request-panel-name"
          >
            {@request.name}
          </.link>
          <div class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("%{move} · asked by %{who} %{when}",
              move: Request.move_text(@request),
              who: @request.asked_by,
              when: When.text(@request.asked_at, @request.site_id)
            )}
            <span :if={@request.site}>· {@request.site}</span>
            <span :if={Request.expires_text(@request)} data-testid="trust-request-panel-expires">
              · {Request.expires_text(@request)}
            </span>
          </div>
          <p :if={@request.reason not in [nil, ""]} class="m-0 mt-1.5 text-[12.5px] text-[#3a382f]">
            {@request.reason}
          </p>
        </div>
        <span
          class={[
            "inline-flex flex-none items-center rounded-[20px] px-[11px] py-1 text-[10.5px] font-bold",
            (@request.ready? && "bg-[#edf7f1] text-[#177a53]") || "bg-[#fdf3dc] text-[#8a5a00]"
          ]}
          data-testid="trust-request-panel-status"
        >
          {Request.status_text(@request.status)}
        </span>
      </div>

      <Components.drawer_section title={gettext("What we measured")} testid="trust-measured">
        <div class="flex flex-col gap-1.5">
          <div
            :for={row <- @measured}
            class="flex items-start gap-2.5 rounded-[11px] border border-[#ecebe6] px-[11px] py-2"
            data-testid={"trust-measured-#{row.key}"}
            data-ok={to_string(row.ok?)}
          >
            <span class={[
              "mt-px flex h-[18px] w-[18px] flex-none items-center justify-center rounded-full text-white",
              (row.ok? && "bg-[#1f9d6b]") || "bg-[#e0a23a]"
            ]}>
              <Components.glyph name={(row.ok? && "check") || "x"} size={11} stroke="2.6" />
            </span>
            <span class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{row.name}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">{row.text}</span>
            </span>
            <span class="flex-none text-[12.5px] font-bold text-[#17161a]">{row.value}</span>
          </div>
        </div>
      </Components.drawer_section>

      <Components.drawer_section title={gettext("Your checklist")} testid="trust-checklist">
        <p :if={@request.checks == []} class="m-0 text-[12.5px] text-[#3a382f]">
          {gettext("This move needs no check by a person.")}
        </p>
        <div class="flex flex-col gap-1.5">
          <div
            :for={check <- @request.checks}
            class={[
              "flex items-start gap-2.5 rounded-[11px] border px-[11px] py-2",
              (check.done? && "border-[#ecebe6] bg-white") || "border-[#f0d5dc] bg-[#fdf8f8]"
            ]}
            data-testid={"trust-check-#{check.key}"}
            data-done={to_string(check.done?)}
          >
            <span class={[
              "mt-px flex h-[18px] w-[18px] flex-none items-center justify-center rounded-full text-white",
              (check.done? && "bg-[#1f9d6b]") || "bg-[#c8546d]"
            ]}>
              <Components.glyph name={(check.done? && "check") || "x"} size={11} stroke="2.6" />
            </span>
            <span class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{check.name}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {check_text(check, @request)}
              </span>
            </span>
            <span class="flex flex-none gap-1.5">
              <button
                :if={check.done?}
                type="button"
                phx-click="trust_take_off"
                phx-value-line={check.key}
                class="h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-2.5 text-[11.5px] font-bold text-[#a23a52]"
                data-testid={"trust-check-#{check.key}-off"}
              >
                {gettext("Take it off")}
              </button>
              <button
                type="button"
                phx-click="trust_record"
                phx-value-line={check.key}
                class="h-8 cursor-pointer rounded-[9px] border border-[#ecebe6] bg-white px-2.5 text-[11.5px] font-bold text-[#4f4bcc]"
                data-testid={"trust-check-#{check.key}-record"}
              >
                {record_label(check)}
              </button>
            </span>
          </div>
        </div>
      </Components.drawer_section>

      <div>
        <button
          type="button"
          phx-click={
            Phoenix.LiveView.JS.toggle(to: "##{@details_id}")
            |> Phoenix.LiveView.JS.toggle_attribute({"aria-expanded", "true", "false"})
          }
          aria-expanded="false"
          aria-controls={@details_id}
          class="cursor-pointer border-0 bg-transparent p-0 text-xs font-extrabold text-[#4f4bcc]"
          data-testid="trust-details-toggle"
        >
          {gettext("Show details")}
        </button>
        <div id={@details_id} class="mt-3 hidden flex-col gap-[18px]" data-testid="trust-details">
          <Components.drawer_section title={gettext("Everything the gate measured")}>
            <Components.drawer_rows rows={evidence_rows(@request.numbers)} />
          </Components.drawer_section>
          <Components.drawer_section title={gettext("The site's rule")}>
            <Components.drawer_rows rows={rule_rows(@request.rule)} />
          </Components.drawer_section>
          <Components.drawer_section title={gettext("Every line of the gate")}>
            <Components.drawer_list items={
              for line <- Page.gate_lines(@card),
                  do: %{
                    title: line.name,
                    note: line.asks <> " " <> line.text,
                    tone: (line.on? && :ok) || :danger
                  }
            } />
          </Components.drawer_section>
        </div>
      </div>
    </div>
    """
  end

  defp measured(request) do
    [
      %{
        key: "runs",
        name: gettext("Runs at this level"),
        text: gettext("Runs that finished, well or failed, since its last level change."),
        value: Request.of_text(request.runs, :runs),
        ok?: request.runs.have >= request.runs.need
      },
      %{
        key: "days",
        name: gettext("Days with runs"),
        text: gettext("The runs must spread over this many days, not one busy afternoon."),
        value: Request.of_text(request.days, :days),
        ok?: request.days.have >= request.days.need
      },
      %{
        key: "in_a_row",
        name: gettext("Good runs in a row"),
        text: gettext("The last runs that finished well, one after another."),
        value: Request.of_text(request.in_a_row, :in_a_row),
        ok?: request.in_a_row.have >= request.in_a_row.need
      },
      %{
        key: "failed",
        name: gettext("Failed runs, last 7 days"),
        text: gettext("None may fail before it goes up."),
        value: ngettext("1 run", "%{count} runs", request.failed),
        ok?: request.failed == 0
      }
    ]
  end

  defp check_text(%{key: "expiry", done?: true}, %{until: until, site_id: site_id}),
    do: gettext("The raise ends on %{day}.", day: When.text(until, site_id))

  defp check_text(%{done?: true, entry: %{"text" => text}}, _request), do: text
  defp check_text(%{key: "expiry"}, _request), do: gettext("Not set: a raise needs an end date.")
  defp check_text(_check, _request), do: gettext("Not checked yet.")

  defp record_label(%{key: "expiry"}), do: gettext("Set the date")
  defp record_label(%{done?: true}), do: gettext("Change")
  defp record_label(_check), do: gettext("Check it")

  defp evidence_rows(numbers) do
    [
      {gettext("Runs at this level"), numbers.runs},
      {gettext("Good runs in a row"), numbers.clean},
      {gettext("Days with runs"), numbers.days},
      {gettext("Failed runs, last 7 days"), numbers.failed_week},
      {gettext("Cards approved as they were, 30 days"), numbers.approved},
      {gettext("Cards sent back, 30 days"), numbers.changes},
      {gettext("Cards rejected, 30 days"), numbers.rejected}
    ]
  end

  defp rule_rows(rule) do
    [
      {gettext("Runs needed"), rule.runs},
      {gettext("Good runs in a row needed"), rule.in_a_row},
      {gettext("Days without a failure"), rule.days},
      {gettext("Drops after failed runs in a row"), rule.drop_after}
    ]
  end

  attr(:form, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp record_window(assigns) do
    assigns =
      assign(assigns,
        form_id: "#{assigns.form.id}-form-#{assigns.round}",
        resource: (assigns.form.line == "expiry" && ExpiryForm) || RecordForm,
        name: name(assigns.form.line)
      )

    ~H"""
    <UIAdapter.window
      id={@form.id}
      icon="checkc"
      title={(@form.line == "expiry" && gettext("When does the raise end?")) || @name}
      sub={gettext("%{line} · %{name}", line: @name, name: @form.request.name)}
      request_close={Windows.ask_close(@form.id)}
      class="sm:w-[min(600px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@form.defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("It is kept with your name. It counts for this request only.")}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close(@form.id)}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trust-record-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Put it on record")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
