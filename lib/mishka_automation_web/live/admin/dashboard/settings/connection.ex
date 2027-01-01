# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Connection do
  @moduledoc """
  One connection's page (#72) at `/admin/dashboard/automation/settings/connections/:slug`, its tab
  in the address (`?tab=overview|used|calls|settings`; an unknown one opens the first). It opens
  from a row of the Settings page's Connections part, a chat platform and a provider's key, and
  keeps Settings marked.

  The address names the connection by its slug (`MishkaAutomationWeb.Routes.connection_path/2`),
  read in the person's own site; a master on All sites reads it in the site the link names
  (`?site=<site_id>`), which the tabs keep. An older address with its id goes to its slug
  (`MishkaAutomationWeb.Settings.Connections.open/3`). A site user never opens another site's
  connection, whatever the address says.

  Every time on the page (the history, the calls, the hours under the chart, when it was refused,
  added, ends and is reminded of) is said in the time zone of the connection's site
  (`MishkaAutomation.Run.List.zone/1`), as the run pages say theirs; a master on All sites sees
  them in that connection's site's zone.

  The head says the connection's health and kind, with All connections, Test it, Pause or Resume,
  Remove and Replace the secret. A band under it says that it was saved just now (while no step uses
  it), or what needs a look: refused, ended, ending
  soon or paused. Four numbers follow, then the tabs:

    * **Overview**: the facts (kind, where it may be sent, when it was last used), the calls of
      the last 24 hours and what changed: its history (`MishkaAutomation.ConnectionChange`, one
      read with the connection, `MishkaAutomationWeb.Settings.Connections.history/2`), each entry
      with who, when and why;
    * **Used by**: the workflows and teams that use it;
    * **Calls**: its latest uses, all or the refused ones, each opening a drawer;
    * **Settings**: the connection's gervaz form (`MishkaAutomation.Resources.Fragments.ConnectionAdmin`)
      in the tab, and the danger zone, where a person may say that the site trusts it
      (`MishkaAutomation.Guard.Trusted`; a chip in the head says so then).

  The connection is real (`MishkaAutomation.Connection`): its health, its dates, Pause, Resume,
  Remove and every change go through its actions, a master's on All sites, where the head also
  names the connection's site (`MishkaCmsCore.Runtime.States.SiteState`, read from memory).
  Pause and Remove ask why first (`MishkaCmsCoreWeb.Live.Admin.Ask`, a needed reason), and
  Replace the secret asks why in its form (`MishkaAutomation.Settings.SecretForm`, filled in for
  a secret that ended or ends soon); the reason is kept in the history and shown there. Its "Seal
  it and test" seals the new secret and runs the connection's test, unless "Test it after saving"
  is off; a band under the head then says how it went, and a failed check says why while the new
  secret is kept.

  What uses it and its calls are read from what its steps kept (`MishkaAutomation.Connection.Calls`):
  the numbers in one aggregate query, Used by in one query (and its count), and Calls a page at a
  time into a stream, off the first paint (`start_async/3`), all or only the refused and failed
  ones. **Test it** runs the connection's own check (`:test`, `:master_test` for a master), off
  the page's process while a band says it is testing; its result is a toast, the connection's
  health and a new line on top of Calls.

  **Remind me**, on a secret that ends soon, keeps a reminder for the person (`:remind_me`,
  `MishkaAutomation.Resources.Changes.ConnectionRemind`): the bell tells them in 3 days, or the day
  before the secret ends when that comes first, and the button and its toast say which ("Remind
  me in 3 days", "Remind me on <day>"). The toast has Undo, and the band then says "Reminder set
  for <day>" with Cancel it (`:forget_reminder`).

  The page follows the site's connections (`MishkaAutomation.Topics.connections/1`), so a change
  made in another tab shows at once and a removed one says so; the site's workflows
  (`Topics.workflows/1`), so a workflow that starts or stops naming it moves Used by (read again
  once for a burst); and the connection's calls
  (`MishkaAutomation.Topics.connection_calls/1`): a call a step makes while the page is open is put
  on top of Calls, and the numbers are read again once for a burst of them.

  A save of the connection by somebody else, or in another tab, is told over the Settings form while
  that holds unsaved words (`MishkaAutomationWeb.Meanwhile`); a form nobody typed in is drawn again with
  what was saved.

  Opened from something that uses more than one connection, a workflow or a provider with a
  second key (`?from=workflow:<id>`, `?from=provider:<id>`), the page says "You came from
  something that uses N connections" under its head, with a switch between them
  (`Connections.came_from/3`, read once for that `from`). A press shows the other connection on
  the same page and tab (`push_patch`), the address keeping where the reader came from.
  """

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`.
  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(MishkaAutomationWeb.SecretPage)

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.settings.connection")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :connection})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Connection, Scope, Workflow}
  alias MishkaAutomation.Connection.Calls
  alias MishkaAutomation.Guard.{Said, Trusted}
  alias MishkaAutomation.Resources.Changes.ConnectionRemind
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Settings.{Channels, Providers, SecretForm}
  alias MishkaAutomation.Topics

  alias MishkaAutomationWeb.{
    Components,
    Meanwhile,
    PersonLink,
    RecordSite,
    Routes,
    UIAdapter,
    Undo
  }

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Settings.{ConnectionCells, Connections, Frame}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, RecordPage, Windows}
  alias MishkaGervaz.Toast

  @tabs ~w(overview used calls settings)
  @secret "connection-secret-window"
  @call "connection-call-drawer"
  @inline "connection-page-form"

  # How long a connection no step uses yet is said to be saved just now, in seconds.
  @new_for 600

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Connection"),
        connection: nil,
        site: nil,
        gone?: false,
        tab: "overview",
        params: %{},
        came_from: %{from: nil, connections: []},
        round: 0,
        saved: 0,
        saved_by: nil,
        log_filter: "all",
        call: nil,
        numbers: nil,
        used: %{workflows: [], count: 0},
        history: [],
        calls_for: nil,
        calls_shown: 0,
        calls_more?: false,
        calls_loading?: true,
        followed: nil,
        testing?: false,
        tested: nil,
        replaced: nil,
        zone: "Etc/UTC"
      )
      |> stream(:calls, [])
      |> Windows.attach(inline: [@inline], start_over: :round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&topics/1)

    {:ok, new_socket}
  end

  defp topics(site_id), do: Topics.connections(site_id) ++ Topics.workflows(site_id)

  @impl true
  def handle_params(%{"slug" => key} = params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"
    site_id = Params.uuid(params["site"])
    from = from(params["from"])

    new_socket =
      socket
      |> assign(tab: tab, params: %{"tab" => params["tab"], "site" => site_id, "from" => from})
      |> load(key, site_id)
      |> came_from(from)
      |> read_calls()

    {:noreply, new_socket}
  end

  defp from("workflow:" <> _id = from) when byte_size(from) <= 80, do: from
  defp from("provider:" <> _id = from) when byte_size(from) <= 80, do: from
  defp from(_other), do: nil

  # What the reader came from is read once for each `from`, not again for each connection of it.
  defp came_from(%{assigns: %{came_from: %{from: from}}} = socket, from), do: socket

  defp came_from(%{assigns: %{connection: %Connection{} = connection}} = socket, from) do
    connections = Connections.came_from(socket.assigns.current_user, connection, from)
    assign(socket, :came_from, %{from: from, connections: connections})
  end

  defp came_from(socket, _from), do: socket

  defp load(%{assigns: %{connection: %Connection{slug: key, site_id: site}}} = socket, key, at)
       when at in [nil, site],
       do: socket

  defp load(socket, key, site_id) do
    case Connections.open(socket.assigns.current_user, key, site_id) do
      {:ok, connection} -> put(socket, connection)
      {:moved, connection} -> push_navigate(socket, to: moved(socket, connection), replace: true)
      {:error, _not_here} -> assign(socket, connection: nil)
    end
  end

  # An older address that named the connection by its id: the same page at its slug.
  defp moved(%{assigns: %{params: params, current_user: user}}, connection) do
    tab = if params["tab"] in @tabs, do: params["tab"]
    Routes.connection_path(connection, tab: tab, site: is_nil(user.site_id), from: params["from"])
  end

  defp put(socket, connection) do
    socket
    |> switched(connection)
    |> assign(
      connection: connection,
      page_title: to_string(connection.name),
      site: site_of(socket.assigns.current_user, connection.site_id),
      zone: RunList.zone(connection.site_id),
      history: Connections.history(socket.assigns.current_user, connection),
      added_by: person(socket.assigns.current_user, connection.owner_id),
      trusted_by: person(socket.assigns.current_user, connection.trusted_by_id),
      gone?: false
    )
    |> read_use()
    |> follow_calls()
  end

  # Another connection on the same page (the switch of what the reader came from): what was
  # shown of the one before (a test's band, a call's drawer, its settings form) is put away.
  defp switched(%{assigns: %{connection: %Connection{id: id}}} = socket, %Connection{id: id}),
    do: socket

  defp switched(%{assigns: %{connection: %Connection{}}} = socket, _connection) do
    socket
    |> assign(tested: nil, replaced: nil, call: nil, testing?: false, dirty_inline: MapSet.new())
    |> assign(:saved_by, nil)
    |> update(:round, &(&1 + 1))
    |> Windows.close(@call)
  end

  defp switched(socket, _connection), do: socket

  defp person(_user, nil), do: nil

  defp person(user, id),
    do: [id] |> MishkaAutomation.People.by_id(user) |> Map.get(id)

  defp read_use(%{assigns: %{connection: %Connection{} = connection}} = socket),
    do: assign(socket, numbers: Calls.numbers(connection), used: Calls.used_by(connection))

  defp read_use(socket), do: socket

  # The page hears the calls of the connection it shows, once it is connected.
  defp follow_calls(%{assigns: %{connection: %{id: id}, followed: id}} = socket), do: socket

  defp follow_calls(%{assigns: %{connection: %{id: id}, followed: before}} = socket) do
    if connected?(socket) do
      if before,
        do:
          Enum.each(
            Topics.connection_calls(before),
            &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1)
          )

      Enum.each(Topics.connection_calls(id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    end

    assign(socket, :followed, id)
  end

  # The calls are read when their tab opens, then only for another connection or another filter.
  # Its lines are a stream, which another tab takes off the page, so coming back reads them again.
  defp read_calls(%{assigns: %{connection: nil}} = socket), do: socket

  defp read_calls(%{assigns: %{tab: tab}} = socket) when tab != "calls",
    do: assign(socket, calls_for: nil, calls_loading?: true)

  defp read_calls(%{assigns: %{connection: %{id: id}, log_filter: f, calls_for: {id, f}}} = s),
    do: s

  defp read_calls(%{assigns: %{connection: connection, log_filter: filter}} = socket) do
    socket
    |> assign(calls_for: {connection.id, filter}, calls_loading?: true)
    |> MishkaGervaz.Messages.start_async(:calls, fn -> Calls.page(connection, filter, 0) end)
  end

  defp site_of(%{site_id: nil}, site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      {:error, :not_found} -> nil
    end
  end

  defp site_of(_site_user, _site_id), do: nil

  @impl true
  def handle_async(:calls, {:ok, %{calls: calls, more?: more?}}, socket) do
    new_socket =
      socket
      |> stream(:calls, calls, reset: true)
      |> assign(calls_shown: length(calls), calls_more?: more?, calls_loading?: false)

    {:noreply, new_socket}
  end

  def handle_async(:calls_more, {:ok, %{calls: calls, more?: more?}}, socket) do
    new_socket =
      socket
      |> stream(:calls, calls, at: -1)
      |> assign(calls_shown: socket.assigns.calls_shown + length(calls), calls_more?: more?)

    {:noreply, new_socket}
  end

  def handle_async(:test, {:ok, {:ok, connection}}, socket) do
    test = connection.__metadata__[:test]

    new_socket =
      socket
      |> assign(testing?: false, tested: test)
      |> reload()
      |> Toast.push(tested_tone(test), tested_text(test), ms: 7000)

    Process.send_after(self(), :tested_seen, 8000)
    {:noreply, new_socket}
  end

  def handle_async(:test, {:ok, {:error, error}}, socket) do
    new_socket =
      socket
      |> assign(:testing?, false)
      |> Toast.push(:error, refused_text(error), ms: 7000)

    {:noreply, new_socket}
  end

  def handle_async(:test, {:exit, _reason}, socket) do
    new_socket =
      socket
      |> assign(:testing?, false)
      |> Toast.push(:error, gettext("The test could not finish. Try it again."))

    {:noreply, new_socket}
  end

  def handle_async(_name, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :calls_loading?, false)}

  # The button says what its press does: "Test it after saving" of the form decides, unless the
  # connection is tested on every save, or is paused and never tested.
  defp seal_label(%{connection: %{paused_at: nil, test_after_save: true}} = assigns),
    do: ~H"""
    {gettext("Seal it and test")}
    """

  defp seal_label(%{connection: %{paused_at: nil}} = assigns) do
    ~H"""
    <span class="hidden group-has-[input[role=switch]:checked]/secret:inline">
      {gettext("Seal it and test")}
    </span>
    <span class="group-has-[input[role=switch]:checked]/secret:hidden">
      {gettext("Seal it")}
    </span>
    """
  end

  defp seal_label(assigns),
    do: ~H"""
    {gettext("Seal it")}
    """

  defp replaced_tone(%{outcome: outcome}) when outcome != :answered, do: :warn
  defp replaced_tone(_passed_or_untested), do: :ok

  defp replaced_why(%{outcome: :refused, status: status}),
    do: gettext("The service answered {$status} and does not take this secret.", status: status)

  defp replaced_why(test), do: tested_text(test)

  defp tested_tone(%{outcome: :answered}), do: :ok
  defp tested_tone(%{outcome: :refused}), do: :error
  defp tested_tone(_test), do: :warn

  defp tested_text(%{outcome: :answered, message: message}) when is_binary(message), do: message

  defp tested_text(%{outcome: :answered, ms: ms, status: status}),
    do: gettext("The test passed. It answered {$status} in {$ms} ms.", status: status, ms: ms)

  defp tested_text(%{outcome: :refused, message: message}), do: message
  defp tested_text(%{status: status, message: message}) when is_integer(status), do: message

  defp tested_text(%{message: message}),
    do: gettext("Nothing came back: {$why}", why: message)

  defp refused_text(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp refused_text(%Ash.Error.Forbidden{}), do: gettext("You may not test this connection.")
  defp refused_text(_error), do: gettext("The test could not run.")

  defp reload(%{assigns: %{connection: %Connection{id: id}}} = socket) do
    case Connections.fetch(socket.assigns.current_user, id) do
      {:ok, connection} -> put(socket, connection)
      {:error, _gone} -> assign(socket, :gone?, true)
    end
  end

  defp reload(socket), do: socket

  ## What the person presses

  @impl true
  def handle_event("came_from", %{"slug" => slug}, socket) do
    %{came_from: %{from: from, connections: connections}, tab: tab} = socket.assigns

    case Enum.find(connections, &(&1.slug == slug)) do
      nil ->
        {:noreply, socket}

      connection ->
        to =
          Routes.connection_path(connection,
            tab: tab != "overview" && tab,
            site: is_nil(socket.assigns.current_user.site_id),
            from: from
          )

        {:noreply, push_patch(socket, to: to)}
    end
  end

  def handle_event("test", _params, %{assigns: %{connection: %{health: :paused}}} = socket),
    do:
      {:noreply,
       Toast.push(socket, :warn, gettext("It is paused. Resume it first, then test it."))}

  def handle_event("test", _params, %{assigns: %{testing?: true}} = socket),
    do: {:noreply, Toast.push(socket, :info, gettext("The test is still running."))}

  def handle_event("test", _params, socket) do
    %{connection: connection, current_user: actor} = socket.assigns

    new_socket =
      socket
      |> assign(testing?: true, tested: nil, replaced: nil)
      |> MishkaGervaz.Messages.start_async(:test, fn ->
        Scope.update(connection, :test, %{}, actor)
      end)

    {:noreply, new_socket}
  end

  def handle_event("pause", _params, %{assigns: %{connection: %{health: :paused}}} = socket),
    do: {:noreply, paused(socket, false)}

  def handle_event("pause", _params, socket) do
    %{connection: connection, used: used} = socket.assigns

    confirm = [
      title: gettext("Pause \"{$name}\"?", name: to_string(connection.name)),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{No step and no bot can use it until you resume it. 1 workflow uses it: it waits at its step and asks a person. The secret stays sealed, nothing is deleted.}}\n* {{No step and no bot can use it until you resume it. {$count} workflows use it: each one waits at its step and asks a person. The secret stays sealed, nothing is deleted.}}",
          count: used.count
        ),
      tone: :warn,
      confirm_label: gettext("Pause it"),
      cancel_label: gettext("Cancel"),
      reason: [
        label: gettext("Why (the others see it)"),
        placeholder: gettext("The service is down for maintenance"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_pause")}
  end

  def handle_event("do_pause", params, socket),
    do: {:noreply, paused(socket, true, reason(params))}

  def handle_event("trust", _params, %{assigns: %{connection: %{trusted_at: nil}}} = socket) do
    confirm = [
      title: gettext("Trust \"{$name}\"?", name: to_string(socket.assigns.connection.name)),
      body:
        gettext(
          "What it answers then counts as this site's own words, so a step that uses them runs by its level. Trust only a system that your own people write into. If customers can write into it, a note or a name, leave this off. What cannot be taken back asks a person either way."
        ),
      tone: :warn,
      confirm_label: gettext("Trust it"),
      cancel_label: gettext("Cancel")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_trust")}
  end

  def handle_event("trust", _params, socket), do: {:noreply, trusted(socket, :untrust)}
  def handle_event("do_trust", _params, socket), do: {:noreply, trusted(socket, :trust)}

  def handle_event("remove", _params, socket) do
    %{connection: connection, used: used} = socket.assigns

    confirm = [
      title: gettext("Remove \"{$name}\"?", name: to_string(connection.name)),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{Its secret is destroyed and cannot be brought back. 1 workflow uses it. It stops at its step and asks, until you give it another connection.}}\n* {{Its secret is destroyed and cannot be brought back. {$count} workflows use it. Each one stops at its step and asks, until you give it another connection.}}",
          count: used.count
        ),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      cancel_label: gettext("Keep it"),
      reason: [
        label: gettext("Why (kept in its history)"),
        placeholder: gettext("We moved to another service"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "do_remove")}
  end

  def handle_event("do_remove", params, socket),
    do: {:noreply, removed(socket, reason(params))}

  def handle_event("secret", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> Windows.open(@secret)

    {:noreply, new_socket}
  end

  def handle_event("remind", _params, socket) do
    %{connection: connection, current_user: actor} = socket.assigns

    new_socket =
      case Connections.act(actor, connection, :remind_me) do
        {:ok, changed} ->
          socket
          |> put(changed)
          |> Toast.push(:info, reminded(changed, socket.assigns.zone), undo: :forget_reminder)

        {:error, error} ->
          Toast.push(socket, :error, refusal(error))
      end

    {:noreply, new_socket}
  end

  def handle_event("forget_reminder", _params, socket), do: {:noreply, forget(socket)}

  def handle_event("log", %{"filter" => value}, socket) when value in ~w(all bad),
    do: {:noreply, socket |> assign(:log_filter, value) |> read_calls()}

  def handle_event("calls_more", _params, socket) do
    %{connection: connection, log_filter: filter, calls_shown: shown} = socket.assigns

    {:noreply,
     MishkaGervaz.Messages.start_async(socket, :calls_more, fn ->
       Calls.page(connection, filter, shown)
     end)}
  end

  def handle_event("call", %{"id" => id}, socket) do
    new_socket =
      case Calls.get(socket.assigns.connection, id) do
        nil -> socket
        call -> socket |> assign(:call, call) |> Windows.open(@call, :drawer)
      end

    {:noreply, new_socket}
  end

  def handle_event("discard", _params, socket) do
    tone_text =
      case Windows.inline_dirty?(socket.assigns) do
        true -> gettext("Your changes were discarded.")
        false -> gettext("There is nothing to discard.")
      end

    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(dirty_inline: MapSet.new(), saved_by: nil)
      |> Toast.push(:info, tone_text)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp reason(%{"reason" => reason}) when is_binary(reason) and reason != "", do: reason
  defp reason(_params), do: nil

  defp paused(socket, on?, reason \\ nil) do
    %{connection: connection, current_user: actor} = socket.assigns
    name = to_string(connection.name)

    case Connections.change(actor, connection, %{paused: on?, reason: reason}) do
      {:ok, changed} when on? ->
        socket
        |> put(changed)
        |> Toast.push(:warn, gettext("\"{$name}\" is paused.", name: name), undo: :resume)

      {:ok, changed} ->
        socket
        |> put(changed)
        |> Undo.forget(&(&1 == :resume))
        |> Toast.push(:ok, gettext("\"{$name}\" is on again.", name: name))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change this connection."))
    end
  end

  defp trusted(socket, turn) do
    %{connection: connection, current_user: actor} = socket.assigns
    name = to_string(connection.name)

    case {Connections.act(actor, connection, turn), turn} do
      {{:ok, changed}, :trust} ->
        socket
        |> put(changed)
        |> Toast.push(:ok, gettext("\"{$name}\" is a trusted source.", name: name))

      {{:ok, changed}, :untrust} ->
        socket
        |> put(changed)
        |> Toast.push(
          :ok,
          gettext(
            "\"{$name}\" is not trusted any more. Runs that had begun keep what they were given.",
            name: name
          )
        )

      {{:error, error}, _turn} ->
        Toast.push(socket, :error, refusal(error))
    end
  end

  defp removed(socket, reason) do
    %{connection: connection, current_user: actor} = socket.assigns

    case Connections.remove(actor, connection, reason) do
      :ok ->
        socket
        |> put_flash(
          :info,
          gettext("\"{$name}\" was removed.", name: to_string(connection.name))
        )
        |> push_navigate(to: Routes.settings_path("connections"))

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not remove this connection."))
    end
  end

  defp forget(socket) do
    %{connection: connection, current_user: actor} = socket.assigns

    case Connections.act(actor, connection, :forget_reminder) do
      {:ok, changed} ->
        socket
        |> put(changed)
        |> Toast.push(:info, gettext("The reminder is taken back. No note is sent."))

      {:error, error} ->
        Toast.push(socket, :error, refusal(error))
    end
  end

  defp reminded(%{remind_at: at, ends_at: ends_at}, zone) do
    case ConnectionRemind.in_three_days?(at, ends_at) do
      true ->
        gettext("You hear again in 3 days. The page of the connection keeps the warning.")

      false ->
        gettext("You hear again on {$day}. The page of the connection keeps the warning.",
          day: day(at, zone)
        )
    end
  end

  defp remind_label(ends_at, zone) do
    at = ConnectionRemind.remind_at(DateTime.utc_now(), ends_at)

    case ConnectionRemind.in_three_days?(at, ends_at) do
      true -> gettext("Remind me in 3 days")
      false -> gettext("Remind me on {$day}", day: day(at, zone))
    end
  end

  defp refusal(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp refusal(_error), do: gettext("You may not change this connection.")

  @impl true
  def handle_info({:toast_undo, :resume}, socket), do: {:noreply, paused(socket, false)}
  def handle_info({:toast_undo, :forget_reminder}, socket), do: {:noreply, forget(socket)}

  def handle_info({:form_saved, :update, %Connection{name: name}}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(dirty_inline: MapSet.new(), saved_by: nil)
      |> reload()
      |> Toast.push(:ok, gettext("The settings of \"{$name}\" are saved.", name: to_string(name)))

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %SecretForm{test: test}}, socket) do
    new_socket =
      socket
      |> Windows.close(@secret)
      |> update(:round, &(&1 + 1))
      |> assign(replaced: test, tested: nil)
      |> reload()
      |> Toast.push(
        replaced_tone(test),
        gettext("The new secret of \"{$name}\" is sealed.",
          name: to_string(socket.assigns.connection.name)
        )
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, SecretForm}, socket),
    do: {:noreply, Windows.close(socket, @secret)}

  def handle_info(:tested_seen, socket), do: {:noreply, assign(socket, :tested, nil)}

  def handle_info(
        %Phoenix.Socket.Broadcast{
          topic: "automation:connection_call:" <> id,
          payload: %{data: %{id: call_id}}
        },
        %{assigns: %{connection: %Connection{id: id} = connection}} = socket
      ) do
    new_socket =
      case Calls.get(connection, call_id) do
        nil -> socket
        call -> heard_call(socket, call)
      end

    {:noreply, LivePage.soon(new_socket, &read_use/1)}
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{payload: %{data: %Workflow{site_id: site_id}}},
        %{assigns: %{connection: %Connection{site_id: site_id}}} = socket
      ),
      do: {:noreply, LivePage.soon(socket, &read_use/1)}

  def handle_info(
        %Phoenix.Socket.Broadcast{event: event, payload: %{data: %{id: id}}} = message,
        %{assigns: %{connection: %Connection{id: id}}} = socket
      ) do
    new_socket =
      case event do
        "destroy" <> _ -> assign(socket, :gone?, true)
        _changed -> socket |> reload() |> saved_elsewhere(message)
      end

    {:noreply, new_socket}
  end

  # The form that said who saved meanwhile holds no change any more: it follows what was saved.
  def handle_info({:form_dirty, _form, false}, %{assigns: %{saved_by: said}} = socket)
      when is_binary(said),
      do: {:noreply, follow_saved(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # The Settings form reads the connection when it is drawn, so one nobody typed in is drawn again.
  defp saved_elsewhere(%{assigns: %{connection: %{id: id}} = assigns} = socket, message) do
    case Meanwhile.saved_by(message, id, [:update, :master_update]) do
      {:ok, person} ->
        case Windows.inline_dirty?(assigns) do
          true ->
            assign(socket, :saved_by, Meanwhile.saved_words(person, assigns.current_user))

          false ->
            follow_saved(socket)
        end

      :none ->
        socket
    end
  end

  defp follow_saved(socket), do: socket |> update(:saved, &(&1 + 1)) |> assign(:saved_by, nil)

  defp heard_call(%{assigns: %{log_filter: "bad"}} = socket, %{outcome: :answered}), do: socket

  defp heard_call(socket, call) do
    socket
    |> stream_insert(:calls, call, at: 0)
    |> update(:calls_shown, &(&1 + 1))
  end

  ## Drawing

  @impl true
  def render(%{connection: nil} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="connection-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.not_here
        title={gettext("This connection is not here")}
        text={
          RecordSite.why(
            @current_user,
            gettext(
              "It may have been removed, or it belongs to another site. The connections of this site are on the Settings page."
            )
          )
        }
        back={gettext("All connections")}
        navigate={Routes.settings_path("connections")}
      />
    </div>
    """
  end

  def render(assigns) do
    %{connection: connection} = assigns

    assigns =
      assign(assigns,
        name: to_string(connection.name),
        kind: ConnectionCells.kind_label(connection.kind),
        health: ConnectionCells.health_entry(connection),
        needs_secret?: connection.health in [:refused, :ended, :ends_soon],
        secret: @secret,
        call_drawer: @call,
        form_id: "#{@inline}-#{assigns.round}-#{assigns.saved}",
        secret_form: "connection-secret-form-#{assigns.round}",
        tabs: tabs(assigns)
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="connection-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={@name}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings"), navigate: Routes.settings_path("connections")},
          %{label: gettext("Connection")}
        ]}
      >
        <:pill>
          <Frame.pill
            tone={pill_tone(@connection.health)}
            label={@health.label}
            big
            testid="connection-health"
          />
          <Components.chip testid="connection-kind">{@kind}</Components.chip>
          <Components.chip
            :if={@connection.trusted_at}
            testid="connection-trusted"
            title={Said.trusted(@connection, @trusted_by, @zone)}
          >
            <Components.glyph name="shield" size={11} /> {gettext("Trusted source")}
          </Components.chip>
          <Components.site_label :if={@site} name={@site} testid="connection-site" />
        </:pill>
        <:sub>
          {gettext(
            "{$kind} · added on {$date}. Named credentials of this site. The secret is sealed and never shown again.",
            kind: @kind,
            date: day(@connection.inserted_at, @zone)
          )}
        </:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
          <Components.action_button
            icon="back"
            navigate={Routes.settings_path("connections")}
            class="h-10"
            data-testid="connection-all"
          >
            {gettext("All connections")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="pulse"
            phx-click="test"
            class="h-10"
            data-testid="connection-test"
          >
            {gettext("Test it")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon={(@connection.health == :paused && "play") || "pause"}
            phx-click="pause"
            class="h-10"
            data-testid="connection-pause"
          >
            {(@connection.health == :paused && gettext("Resume")) || gettext("Pause")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="trash"
            phx-click="remove"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="connection-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
          <Components.action_button
            :if={!@gone?}
            icon="key"
            variant={(@needs_secret? && :primary) || :secondary}
            phx-click="secret"
            class={!@needs_secret? && "h-10"}
            data-testid="connection-secret"
          >
            {gettext("Replace the secret")}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />
      <.came_from came_from={@came_from} connection={@connection} />

      <.testing :if={@testing?} />
      <.tested :if={@tested && !@testing? && @connection.health != :paused} test={@tested} />
      <.replaced :if={@replaced && !@testing?} test={@replaced} />
      <.band
        :if={!@testing? && !(@replaced && @connection.health == :failed)}
        connection={@connection}
        used={@used.count}
        last_call={@numbers.last_call}
        gone?={@gone?}
        zone={@zone}
      />

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="connection-stats">
        <Frame.stat
          label={gettext("Used by")}
          value={@used.count}
          note={
            gettext(".input {$count :number}\n.match $count\none {{workflow}}\n* {{workflows}}",
              count: @used.count
            )
          }
        />
        <Frame.stat
          label={gettext("Last used")}
          value={ago(@connection.last_used_at)}
          note={last_note(@connection, @used)}
        />
        <Frame.stat
          label={gettext("Calls today")}
          value={Localized.number(@numbers.calls_today)}
          note={refused_note(@connection, @numbers, @zone)}
          tone={@connection.health == :refused && :bad}
        />
        <Frame.stat
          label={gettext("Ends")}
          value={ends(@connection.ends_at)}
          note={ends_note(@connection.ends_at, @zone)}
          tone={@connection.health in [:refused, :ended] && :bad}
        />
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} guard={Windows.inline_dirty?(assigns)} />

      <.overview
        :if={@tab == "overview"}
        connection={@connection}
        kind={@kind}
        numbers={@numbers}
        history={@history}
        user={@current_user}
        added_by={@added_by}
        zone={@zone}
      />
      <.used :if={@tab == "used"} used={@used} connection={@connection} />
      <.calls
        :if={@tab == "calls"}
        calls={@streams.calls}
        shown={@calls_shown}
        more?={@calls_more?}
        loading?={@calls_loading?}
        filter={@log_filter}
        name={@name}
        zone={@zone}
      />
      <.settings
        :if={@tab == "settings"}
        connection={@connection}
        user={@current_user}
        form_id={@form_id}
        dirty?={Windows.inline_dirty?(assigns)}
        saved_by={@saved_by}
        trusted_by={@trusted_by}
        zone={@zone}
      />

      <UIAdapter.window
        id={@secret}
        icon="key"
        title={gettext("Replace the secret of \"{$name}\"", name: @name)}
        sub={
          gettext(
            "The old secret stops working here at once. The new one is sealed and never shown again."
          )
        }
        request_close={Windows.ask_close(@secret)}
        class="group/secret sm:w-[min(780px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@secret_form}
          resource={SecretForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={
            %{
              connection_id: @connection.id,
              ends_in: replace_ends(@connection),
              reason: replace_reason(@connection.health)
            }
          }
        />
        <:footer>
          <p class="m-0 flex-[1_1_200px] text-[11.5px] leading-[1.45] font-semibold text-[#6f6d68]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 workflow uses this connection. It goes on with the new secret from its next step.}}\n* {{{$count} workflows use this connection. They go on with the new secret from their next step.}}",
              count: @used.count
            )}
          </p>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@secret)}
            data-testid="connection-secret-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@secret_form <> "-form"}
            data-testid="connection-secret-save"
            phx-disable-with={gettext("Sealing the secret…")}
          >
            <.seal_label connection={@connection} />
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={@call_drawer}
        title={(@call && call_title(@call)) || gettext("A call")}
        sub={@call && @name <> " · " <> ConnectionCells.when_text(@call.at, @zone)}
        icon="pulse"
        tone={@call && call_tone(@call)}
        chips={(@call && [{call_tone(@call), result_text(@call)}]) || []}
        ui={UIAdapter}
      >
        <div :if={@call} class="flex flex-col gap-[18px]" data-testid="connection-call">
          <Components.drawer_section title={gettext("The call")}>
            <Components.drawer_rows rows={[
              {gettext("When"), ConnectionCells.when_text(@call.at, @zone)},
              {gettext("Who"), who_text(@call)},
              {gettext("What"), what_text(@call)},
              {gettext("Result"), result_text(@call)},
              {gettext("Time taken"), (@call.ms && Localized.number(@call.ms) <> " ms") || "—"}
            ]} />
          </Components.drawer_section>
          <Components.drawer_section :if={@call.message} title={gettext("What it said")}>
            <p class="m-0 text-[12.5px] leading-normal font-medium text-[#3a382f]">
              {@call.message}
            </p>
          </Components.drawer_section>
          <Components.drawer_note>
            {gettext(
              "The secret is added to the request on its way out and is never written down, so it is not in this record."
            )}
          </Components.drawer_note>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            :if={@call && @call.run_id}
            navigate={Routes.run_path(@call.run_id)}
            data-testid="connection-call-run"
          >
            {gettext("Open the run")}
          </Components.action_button>
          <Components.action_button phx-click={Windows.ask_close(@call_drawer)}>
            {gettext("Close")}
          </Components.action_button>
        </:footer>
      </Windows.drawer>

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp tabs(assigns) do
    path = Routes.connection_path(assigns.connection)

    [
      {"overview", gettext("Overview"), nil},
      {"used", gettext("Used by"), assigns.used.count},
      {"calls", gettext("Calls"), assigns.numbers.calls_today},
      {"settings", gettext("Settings"), nil}
    ]
    |> Enum.map(fn {key, label, count} ->
      %{
        key: key,
        label: label,
        count: count,
        patch: RecordPage.tab_path(path, assigns.params, key)
      }
    end)
  end

  ## The band under the head

  attr(:came_from, :map, required: true)
  attr(:connection, :map, required: true)

  defp came_from(%{came_from: %{connections: [_, _ | _]}} = assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-2.5" data-testid="connection-came-from">
      <span class="text-xs font-medium text-[#6f6d68]">
        {gettext("You came from something that uses {$count} connections:",
          count: length(@came_from.connections)
        )}
      </span>
      <Components.segmented
        options={Enum.map(@came_from.connections, &%{value: &1.slug, label: to_string(&1.name)})}
        value={@connection.slug}
        event="came_from"
        param="slug"
        label={gettext("Its connections")}
        testid="connection-came-from-pick"
      />
    </div>
    """
  end

  defp came_from(assigns), do: ~H""

  defp testing(assigns) do
    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#dcdafa] bg-[#f6f5fe] px-[18px] py-[13px]"
      data-testid="connection-testing"
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class="flex h-9 w-9 flex-none animate-pulse items-center justify-center rounded-[10px] bg-[#e9e8fc] text-[#4f4bcc]">
          <Components.glyph name="pulse" size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Testing the connection")}
          </div>
          <div class="mt-2 h-1.5 overflow-hidden rounded-full bg-[#e9e8fc]">
            <div class="h-full w-2/3 animate-pulse rounded-full bg-[#6d69e6]"></div>
          </div>
          <div class="mt-1.5 flex flex-wrap gap-x-4 text-[11.5px] font-semibold text-[#6f6d68]">
            <span>{gettext("Asking the service")}</span>
            <span>{gettext("Waiting for its answer")}</span>
            <span>{gettext("Reading the answer")}</span>
          </div>
        </div>
      </div>
    </section>
    """
  end

  attr(:test, :map, required: true)

  defp tested(%{test: %{outcome: :answered}} = assigns) do
    ~H"""
    <.plain tone={:ok} icon="check" title={gettext("The test passed")} text={tested_text(@test)} />
    """
  end

  defp tested(assigns), do: ~H""

  attr(:test, :map, required: true)

  defp replaced(%{test: %{outcome: :answered}} = assigns) do
    ~H"""
    <section data-testid="connection-replaced" data-outcome={@test.outcome}>
      <.plain
        tone={:ok}
        icon="check"
        title={gettext("The new secret is sealed and the test passed.")}
        text={tested_text(@test)}
      />
    </section>
    """
  end

  defp replaced(assigns) do
    ~H"""
    <section data-testid="connection-replaced" data-outcome={@test.outcome}>
      <.plain
        tone={:bad}
        icon="warn"
        title={gettext("The new secret is sealed, but the check failed")}
        text={
          gettext(
            "{$why} The new secret is kept, as you gave it. Check it at the service, then test it again or replace it.",
            why: replaced_why(@test)
          )
        }
      >
        <Components.action_button phx-click="test">{gettext("Test it again")}</Components.action_button>
      </.plain>
    </section>
    """
  end

  attr(:connection, Connection, required: true)
  attr(:used, :integer, required: true, doc: "how many workflows use it")
  attr(:gone?, :boolean, required: true)
  attr(:zone, :string, required: true)
  attr(:last_call, :map, default: nil)

  defp band(%{gone?: true} = assigns) do
    ~H"""
    <.plain
      tone={:bad}
      icon="trash"
      title={gettext("This connection was removed")}
      text={gettext("Someone removed it a moment ago. What used it waits at its step and asks.")}
    >
      <Components.action_button navigate={Routes.settings_path("connections")}>
        {gettext("All connections")}
      </Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :refused}} = assigns) do
    ~H"""
    <section
      class="mk-in rounded-2xl border border-[#f0d5dc] bg-[#fdf4f6] px-[18px] py-4"
      data-testid="connection-band"
    >
      <div class="flex flex-wrap items-start gap-3">
        <Frame.tile tone={:r} icon="warn" size={36} radius="rounded-[10px]" />
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("This connection is refused")}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
            {gettext(
              "The other side said no to its secret at {$time}. Make a new one at the service and replace it here. Nothing else has to change.",
              time: ConnectionCells.when_text(@connection.refused_at, @zone)
            )}
          </div>
        </div>
        <div class="flex flex-wrap gap-2">
          <Components.action_button phx-click="test" class="border-[#f0d5dc]!">
            {gettext("Test it again")}
          </Components.action_button>
          <Components.action_button variant={:primary} phx-click="secret" class="h-9! text-[12.5px]!">
            {gettext("Replace the secret")}
          </Components.action_button>
        </div>
      </div>
      <div class={[Components.dark_block_class(), "mt-3 rounded-xl px-[13px] py-[11px]"]}>
        <div class="text-[10.5px] font-bold text-[#f08aa0]">{gettext("The latest call")}</div>
        <div class={[
          "mt-1.5 text-[11.5px] leading-[1.6] text-[#e8e6f0] [overflow-wrap:anywhere]",
          Components.mono_font()
        ]}>
          {latest_text(@last_call, @connection, @zone)}
        </div>
      </div>
    </section>
    """
  end

  defp band(%{connection: %{health: :failed}} = assigns) do
    ~H"""
    <section data-testid="connection-failed">
      <.plain
        tone={:bad}
        icon="warn"
        title={
          gettext("Its last test failed, {$when}",
            when: ConnectionCells.when_text(@connection.failed_at, @zone)
          )
        }
        text={@connection.failed_why || ""}
      >
        <Components.action_button phx-click="test">{gettext("Test it again")}</Components.action_button>
      </.plain>
    </section>
    """
  end

  defp band(%{connection: %{health: :ended}} = assigns) do
    ~H"""
    <.plain
      tone={:bad}
      icon="clock"
      title={gettext("Its secret ended on {$date}", date: day(@connection.ends_at, @zone))}
      text={
        gettext(
          "Every call is refused now. Make a new one at the service and replace it here. Nothing else has to change."
        )
      }
    >
      <Components.action_button phx-click="secret">{gettext("Replace the secret")}</Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :paused}} = assigns) do
    ~H"""
    <.plain
      tone={:mute}
      icon="pause"
      title={gettext("Paused")}
      text={gettext("No step and no bot can use it. What needs it waits at its step and asks.")}
    >
      <Components.action_button phx-click="pause">{gettext("Resume it")}</Components.action_button>
    </.plain>
    """
  end

  defp band(%{connection: %{health: :ends_soon}} = assigns) do
    ~H"""
    <.plain
      tone={:warn}
      icon="clock"
      title={gettext("Its secret ends {$when}", when: ends(@connection.ends_at))}
      text={
        gettext(
          "After that every call is refused. Make a new one at the service and replace it here. Nothing else has to change."
        )
      }
    >
      <Components.action_button :if={is_nil(@connection.remind_at)} phx-click="remind">
        {remind_label(@connection.ends_at, @zone)}
      </Components.action_button>
      <span
        :if={@connection.remind_at}
        class="text-[12px] font-semibold whitespace-nowrap text-[#5c5a54]"
        data-testid="connection-reminder"
      >
        {gettext("Reminder set for {$day}", day: day(@connection.remind_at, @zone))}
      </span>
      <Components.action_button :if={@connection.remind_at} phx-click="forget_reminder">
        {gettext("Cancel it")}
      </Components.action_button>
    </.plain>
    """
  end

  defp band(%{used: 0, connection: connection} = assigns) do
    assigns = assign(assigns, :new?, new?(connection))

    ~H"""
    <.plain
      :if={@new?}
      tone={:info}
      icon="key"
      title={gettext("Saved just now")}
      text={
        gettext(
          "No step uses it yet. Pick it on a step in the builder, or on a trigger of a workflow."
        )
      }
    />
    """
  end

  defp band(assigns), do: ~H""

  # New until something uses it: a test made as it was saved has the row's own time, so it is none.
  defp new?(%{inserted_at: at, last_used_at: used_at}) do
    fresh? = DateTime.diff(DateTime.utc_now(), at) < @new_for
    fresh? and (is_nil(used_at) or DateTime.compare(used_at, at) != :gt)
  end

  attr(:tone, :atom, required: true)
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  slot(:inner_block)

  defp plain(assigns) do
    assigns = assign(assigns, :look, look(assigns.tone))

    ~H"""
    <section
      class={["mk-in rounded-2xl border px-[18px] py-[13px]", @look.box]}
      data-testid="connection-band"
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class={["flex h-9 w-9 flex-none items-center justify-center rounded-[10px]", @look.tile]}>
          <Components.glyph name={@icon} size={18} />
        </span>
        <div class="min-w-0 flex-[1_1_380px]">
          <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@title}
          </div>
          <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">{@text}</div>
        </div>
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  defp look(:warn),
    do: %{box: "border-[#f0e1b8] bg-[#fffdf6]", tile: "bg-[#fbf0e3] text-[#8a5a00]"}

  defp look(:ok),
    do: %{box: "border-[#cfe8da] bg-[#f3faf6]", tile: "bg-[#e3f3ea] text-[#1f7a52]"}

  defp look(:info),
    do: %{box: "border-[#dcdafa] bg-[#f6f5fe]", tile: "bg-[#e9e8fc] text-[#4f4bcc]"}

  defp look(:mute),
    do: %{box: "border-[#e4e2dc] bg-[#f7f6f3]", tile: "bg-[#eceae4] text-[#5c5a54]"}

  defp look(_bad),
    do: %{box: "border-[#f0d5dc] bg-[#fdf4f6]", tile: "bg-[#fbe3e8] text-[#a23a52]"}

  ## Overview

  attr(:connection, Connection, required: true)
  attr(:kind, :string, required: true)
  attr(:numbers, :map, required: true)
  attr(:history, :list, required: true)
  attr(:user, :map, required: true)
  attr(:added_by, :map, default: nil, doc: "who added it, `%{id:, name:}`; nil for an older row")
  attr(:zone, :string, required: true)

  defp overview(assigns) do
    assigns =
      assign(assigns,
        provider: Providers.of_key(assigns.connection.site_id, assigns.connection.id),
        channel: Channels.of_connection(Channels.all(), to_string(assigns.connection.name)),
        peak:
          assigns.numbers.bars |> Enum.map(fn {ok, bad} -> ok + bad end) |> Enum.max(fn -> 1 end)
      )

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)]"
      data-testid="connection-overview"
    >
      <Frame.part
        title={gettext("Facts")}
        sub={@connection.description || gettext("No sentence says what it is for yet.")}
      >
        <Frame.facts
          mono={[gettext("May reach")]}
          rows={[
            {gettext("Kind"), @kind},
            {gettext("Secret"), gettext("Sealed: it can be replaced, not read.")},
            {gettext("May reach"), reach(@connection)},
            {gettext("A step gets it"), gettext("Only while it runs")},
            {gettext("It never appears in"), gettext("A run row, a log, a page")},
            {gettext("Who may use it"), ConnectionCells.who_text(@connection.who)},
            {gettext("Added by"), added_by_fact(@added_by, @user)},
            {gettext("Last used"), ago(@connection.last_used_at)},
            {gettext("Last test"), ago(@numbers.last_test_at)}
          ]}
        />
        <div :if={@provider || (@channel && @channel.plugin)} class="mt-3 flex flex-wrap gap-2">
          <Components.action_button
            :if={@provider}
            icon="spark"
            navigate={Routes.provider_path(@provider.id)}
            class="h-8!"
            data-testid="connection-provider"
          >
            {gettext("Its provider")}
          </Components.action_button>
          <Components.action_button
            :if={@channel && @channel.plugin}
            icon="chat"
            navigate={Routes.plugin_path(@channel.plugin)}
            class="h-8!"
            data-testid="connection-channel"
          >
            {gettext("Its channel page")}
          </Components.action_button>
        </div>
      </Frame.part>

      <div class="flex flex-col gap-4">
        <Frame.part
          title={gettext("Calls, last 24 hours")}
          sub={gettext("Each bar is one hour. Rose is refused.")}
        >
          <:tools>
            <Frame.pill tone={live_tone(@connection.health)} label={live_text(@connection.health)} />
          </:tools>
          <div
            class="mt-3.5 flex h-[92px] items-end gap-1 border-b border-[#ecebe6]"
            data-testid="connection-bars"
          >
            <span
              :for={{{ok, bad}, hour} <- Enum.with_index(@numbers.bars)}
              class="flex flex-[1_1_0] flex-col-reverse gap-px"
            >
              <span
                class={[
                  "rounded-t-[2px]",
                  (hour == 23 && "bg-[#6d69e6]") || "bg-[#8fcfab]"
                ]}
                style={"height: #{bar(ok, @peak)}px"}
              ></span>
              <span
                :if={bad > 0}
                class="rounded-t-[2px] bg-[#c8546d]"
                style={"height: #{bar(bad, @peak)}px"}
              ></span>
            </span>
          </div>
          <div class={[
            "mt-[5px] flex justify-between text-[10px] text-[#6f6d68]",
            Components.mono_font()
          ]}>
            <span :for={label <- hour_labels(@numbers.first_hour, @zone)}>{label}</span>
          </div>
        </Frame.part>

        <Frame.part
          title={gettext("What changed")}
          sub={gettext("Every change to a connection is kept.")}
        >
          <div class="mt-3 flex flex-col gap-1.5" data-testid="connection-changes">
            <p
              :if={@history == []}
              class="m-0 text-[12.5px] font-medium text-[#6f6d68]"
              data-testid="connection-changes-empty"
            >
              {gettext("Nothing was changed yet.")}
            </p>
            <div
              :for={change <- @history}
              class="flex items-start justify-between gap-2 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-2"
              data-testid="connection-change"
              data-kind={change.kind}
            >
              <span class="flex min-w-0 items-start gap-[9px]">
                <span class={["mt-[5px] h-2 w-2 shrink-0 rounded-full", dot(change_tone(change))]}></span>
                <span class="flex min-w-0 flex-col gap-0.5">
                  <span class="text-[12.5px] font-semibold text-[#17161a]">
                    {change_text(change)}
                  </span>
                  <span class="text-[11.5px] font-medium text-[#6f6d68]">
                    {who(change, @user)}
                  </span>
                  <span
                    :if={change.reason}
                    class="text-[11.5px] font-medium break-words text-[#3a382f]"
                    data-testid="connection-change-reason"
                  >
                    {gettext("Why: {$reason}", reason: change.reason)}
                  </span>
                </span>
              </span>
              <span class="shrink-0 text-[11.5px] font-medium text-[#6f6d68]">
                {day(change.inserted_at, @zone) <> ", " <> clock(change.inserted_at, @zone)}
              </span>
            </div>
          </div>
        </Frame.part>
      </div>
    </div>
    """
  end

  ## Used by

  attr(:used, :map, required: true)
  attr(:connection, Connection, required: true)

  defp used(assigns) do
    ~H"""
    <Frame.part
      flush
      flush_top={16}
      title={gettext("Used by")}
      sub={
        gettext(
          "Removing or pausing it stops these. Each one would wait at its step and ask. Press a row to open it."
        )
      }
      testid="connection-used"
    >
      <div :if={@used.workflows != []} class="overflow-x-auto">
        <div class="min-w-[640px]">
          <div class="grid grid-cols-[minmax(0,1.4fr)_minmax(0,1.3fr)_minmax(0,1fr)_110px_130px] items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]">
            <span>{gettext("Workflow or team")}</span>
            <span>{gettext("Step")}</span>
            <span>{gettext("Through")}</span>
            <span>{gettext("Last used")}</span>
            <span>{gettext("State")}</span>
          </div>
          <.link
            :for={workflow <- @used.workflows}
            navigate={Routes.workflow_path(workflow.id)}
            class="mk-row grid grid-cols-[minmax(0,1.4fr)_minmax(0,1.3fr)_minmax(0,1fr)_110px_130px] items-center gap-3 border-b border-[#f0efea] px-5 py-[13px] text-inherit no-underline"
            data-testid="connection-used-row"
          >
            <span class="text-[13px] font-bold text-[#17161a]">{workflow.name}</span>
            <span class="text-xs font-medium text-[#6f6d68]">
              {workflow |> Calls.steps(@connection) |> Enum.map_join(", ", &elem(&1, 0))}
            </span>
            <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>
              {workflow
              |> Calls.steps(@connection)
              |> Enum.map(&elem(&1, 1))
              |> Enum.uniq()
              |> Enum.join(", ")}
            </span>
            <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>
              {(workflow.last_call_at && ago(workflow.last_call_at)) || gettext("not yet")}
            </span>
            <span>
              <Frame.pill
                tone={used_tone(workflow)}
                label={used_state(workflow)}
                testid="connection-used-state"
              />
            </span>
          </.link>
        </div>
      </div>
      <div
        :if={@used.workflows == []}
        class="mx-5 mb-5 rounded-xl border border-dashed border-[#e4e2dc] px-4 py-6 text-center"
        data-testid="connection-used-empty"
      >
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No workflow uses it yet")}</div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("A step picks it by its name in the builder. Then it shows here.")}
        </div>
        <Components.action_button navigate={Routes.workflows_path()} class="mt-3 h-8!">
          {gettext("Open Workflows")}
        </Components.action_button>
      </div>
      <div
        :if={@used.count > length(@used.workflows)}
        class="px-5 py-3 text-xs font-medium text-[#6f6d68]"
        data-testid="connection-used-more"
      >
        {gettext("And {$count} more. The list shows the ones that used it last.",
          count: Localized.number(@used.count - length(@used.workflows))
        )}
      </div>
    </Frame.part>
    """
  end

  defp used_tone(%{last_outcome: :refused}), do: :bad
  defp used_tone(%{state: :active}), do: :ok
  defp used_tone(_workflow), do: :mute

  defp used_state(%{last_outcome: :refused}), do: gettext("Failing")
  defp used_state(%{state: :active}), do: gettext("Healthy")
  defp used_state(%{state: :paused}), do: gettext("Paused")
  defp used_state(_workflow), do: gettext("Draft")

  ## Calls

  attr(:calls, :any, required: true)
  attr(:shown, :integer, required: true)
  attr(:more?, :boolean, required: true)
  attr(:loading?, :boolean, required: true)
  attr(:filter, :string, required: true)
  attr(:name, :string, required: true)
  attr(:zone, :string, required: true)

  defp calls(assigns) do
    ~H"""
    <section
      class={[Components.dark_block_class(), "rounded-[18px] px-5 py-[18px] text-white"]}
      data-testid="connection-calls"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <span class="flex items-center gap-2 text-[13px] font-bold">
          <Components.glyph name="pulse" size={15} />
          {gettext("Its latest uses")}
        </span>
        <div class="flex gap-1.5">
          <button
            :for={{value, label} <- [{"all", gettext("All")}, {"bad", gettext("Refused")}]}
            type="button"
            phx-click="log"
            phx-value-filter={value}
            aria-pressed={to_string(@filter == value)}
            class={[
              "h-7 cursor-pointer rounded-lg border-0 px-3 text-xs font-bold",
              (@filter == value && "bg-[#2c2a31] text-white") || "bg-transparent text-[#a8a5a0]"
            ]}
            data-testid={"connection-calls-" <> value}
          >
            {label}
          </button>
        </div>
      </div>
      <div class="mt-[5px] text-xs leading-normal font-medium text-[#b3b0a8]">
        {gettext(
          "Who used it, for what, and what came back. The secret itself is never in a log. Press a line to see it."
        )}
      </div>
      <div
        id="connection-call-lines"
        phx-update="stream"
        class={["mt-3 flex flex-col gap-[3px] text-[11px] leading-normal", Components.mono_font()]}
      >
        <button
          :for={{dom_id, call} <- @calls}
          id={dom_id}
          type="button"
          phx-click="call"
          phx-value-id={call.id}
          class="mk-in flex w-full cursor-pointer gap-2.5 rounded-[7px] border-0 bg-transparent px-1.5 py-1 text-left font-[inherit] text-[length:inherit] hover:bg-[#232129]"
          data-testid="connection-call-line"
          data-outcome={call.outcome}
        >
          <span class="w-12 flex-none text-[#8a877f]">{ConnectionCells.when_text(call.at, @zone)}</span>
          <span class="min-w-0 flex-auto text-[#c9c7d1]">
            {who_text(call)} · {what_text(call)}
          </span>
          <span class={["flex-none", log_tone(line_tone(call))]}>{result_text(call)}</span>
        </button>
      </div>
      <div
        :if={@shown == 0 and !@loading?}
        class="mt-3 rounded-[10px] border border-dashed border-[#3a3842] p-3.5 text-center text-xs font-semibold text-[#8a877f]"
        data-testid="connection-calls-empty"
      >
        {(@filter == "all" && gettext("It was not used yet.")) || gettext("Nothing was refused.")}
      </div>
      <div
        :if={@loading? and @shown == 0}
        class="mt-3 h-16 animate-pulse rounded-[10px] bg-[#232129]"
      >
      </div>
      <div class="mt-3 flex flex-wrap items-center justify-between gap-2">
        <span class="text-[11px] font-medium text-[#8a877f]">
          {gettext("The log keeps every call as long as the journal. Secrets are never written.")}
        </span>
        <button
          :if={@more?}
          type="button"
          phx-click="calls_more"
          class="h-8 cursor-pointer rounded-lg border border-[#3a3842] bg-transparent px-3 text-xs font-bold text-white hover:bg-[#232129]"
          data-testid="connection-calls-more"
        >
          {gettext("Show older calls")}
        </button>
      </div>
    </section>
    """
  end

  defp call_tone(%{outcome: :answered}), do: :ok
  defp call_tone(%{outcome: :refused}), do: :danger
  defp call_tone(_call), do: :warn

  defp line_tone(%{outcome: :answered}), do: :ok
  defp line_tone(%{outcome: :refused}), do: :bad
  defp line_tone(_call), do: :warn

  defp log_tone(:ok), do: "text-[#4fd39f]"
  defp log_tone(:bad), do: "text-[#f08aa0]"
  defp log_tone(:warn), do: "text-[#f0b453]"

  defp added_by_fact(nil, _user), do: gettext("someone")
  defp added_by_fact(person, user), do: added_by_link(%{person: person, user: user})

  attr(:person, :map, required: true)
  attr(:user, :map, required: true)

  defp added_by_link(assigns) do
    ~H"""
    <PersonLink.name
      id={@person.id}
      name={@person.name}
      viewer={@user}
      link_class="underline decoration-[#d9d7d0] underline-offset-2"
      data-testid="connection-added-by"
    />
    """
  end

  ## Settings

  attr(:connection, Connection, required: true)
  attr(:user, :map, required: true)
  attr(:form_id, :string, required: true)
  attr(:dirty?, :boolean, required: true)
  attr(:saved_by, :string, default: nil)
  attr(:trusted_by, :map, default: nil, doc: "Who said the site trusts it, when known.")
  attr(:zone, :string, required: true)

  defp settings(assigns) do
    paused? = assigns.connection.health == :paused
    assigns = assign(assigns, paused?: paused?, may_trust: Trusted.may(assigns.connection))

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)]"
      data-testid="connection-settings"
    >
      <Frame.part
        title={gettext("Settings of this connection")}
        sub={gettext("The secret is not here. It can be replaced, not read.")}
      >
        <:tools>
          <span
            :if={@dirty?}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
            data-testid="connection-settings-dirty"
          >
            {gettext("Changes not saved")}
          </span>
        </:tools>
        <Meanwhile.saved_notice said={@saved_by} testid="connection-saved-by" class="mt-3" />
        <div class="mt-4">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={Connection}
            current_user={@user}
            record_id={@connection.id}
            submit={:external}
            notify_dirty
          />
        </div>
        <div class="mt-[18px] flex justify-end gap-2">
          <Components.action_button
            phx-click="discard"
            class="h-10"
            data-testid="connection-settings-discard"
          >
            {gettext("Discard")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="connection-settings-save"
          >
            {gettext("Save changes")}
          </Components.action_button>
        </div>
      </Frame.part>

      <Frame.part title={gettext("Danger zone")} class="border-[#f0d5dc]!" testid="connection-danger">
        <div class="mt-3 flex flex-col gap-2.5">
          <div
            class="flex flex-wrap items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[11px]"
            data-testid="connection-trust"
            data-trusted={to_string(@connection.trusted_at != nil)}
          >
            <span class="flex-[1_1_180px]">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {(@connection.trusted_at && gettext("Trusted source")) ||
                  gettext("Trust what it answers")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {trust_line(@connection, @may_trust, @trusted_by, @zone)}
              </span>
            </span>
            <Components.action_button
              :if={@connection.trusted_at || @may_trust == :ok}
              phx-click="trust"
              class="flex-none whitespace-nowrap"
              data-testid="connection-trust-turn"
            >
              {(@connection.trusted_at && gettext("Stop trusting it")) || gettext("Trust it")}
            </Components.action_button>
          </div>
          <div class="flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {(@paused? && gettext("Resume this connection")) || gettext("Pause this connection")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {(@paused? && gettext("Steps and bots can use it again.")) ||
                  gettext("Nothing can use it until you resume it. Nothing is deleted.")}
              </span>
            </span>
            <Components.action_button phx-click="pause" class="flex-none whitespace-nowrap">
              {(@paused? && gettext("Resume")) || gettext("Pause")}
            </Components.action_button>
          </div>
          <div class="flex items-center gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-[11px]">
            <span class="flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {gettext("Remove this connection")}
              </span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {gettext("The secret is destroyed. What uses it stops at its step and asks.")}
              </span>
            </span>
            <Components.action_button
              phx-click="remove"
              class="flex-none whitespace-nowrap border-[#f0d5dc]! text-[#a23a52]!"
            >
              {gettext("Remove")}
            </Components.action_button>
          </div>
        </div>
      </Frame.part>
    </div>
    """
  end

  ## Words and numbers

  defp trust_line(%{trusted_at: %DateTime{}} = connection, _may, by, zone),
    do:
      Said.trusted(connection, by, zone) <>
        " " <> gettext("What it answers counts as this site's own words.")

  defp trust_line(_connection, {:error, why}, _by, _zone), do: why

  defp trust_line(_connection, :ok, _by, _zone),
    do:
      gettext(
        "Off: a person looks first when a step sends on what it answered. Turn it on for a system only your own people write into."
      )

  defp pill_tone(:ok), do: :ok
  defp pill_tone(:ends_soon), do: :warn
  defp pill_tone(quiet) when quiet in [:paused, :untested], do: :mute
  defp pill_tone(_bad), do: :bad

  defp live_tone(:ok), do: :ok
  defp live_tone(:ends_soon), do: :ok
  defp live_tone(quiet) when quiet in [:paused, :untested], do: :mute
  defp live_tone(_bad), do: :bad

  defp live_text(health) when health in [:ok, :ends_soon], do: gettext("Live")
  defp live_text(:paused), do: gettext("Paused")
  defp live_text(:untested), do: gettext("Not tested yet")
  defp live_text(:failed), do: gettext("Test failed")
  defp live_text(_bad), do: gettext("Refused")

  defp reach(%{base_url: nil}), do: gettext("nothing: it only checks what arrives")

  defp reach(%{base_url: url}) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _other -> url
    end
  end

  # Why a secret that ended or ends soon is replaced goes without saying: the form fills it in.
  defp replace_reason(:ended), do: gettext("The old secret ended.")
  defp replace_reason(:ends_soon), do: gettext("The old secret ends soon.")
  defp replace_reason(_health), do: nil

  # A new secret has an end of its own; the old date is offered only while it is still far away.
  defp replace_ends(%{ends_at: %DateTime{}, health: health})
       when health not in [:ended, :ends_soon],
       do: "keep"

  defp replace_ends(_connection), do: "never"

  defp change_text(%{kind: :added}), do: gettext("Added")
  defp change_text(%{kind: :secret_replaced}), do: gettext("Secret replaced")
  defp change_text(%{kind: :changed}), do: gettext("Settings changed")
  defp change_text(%{kind: :tested, outcome: :answered}), do: gettext("Tested: it works")
  defp change_text(%{kind: :tested, outcome: :refused}), do: gettext("Tested: refused")
  defp change_text(%{kind: :tested}), do: gettext("Tested: no answer")
  defp change_text(%{kind: :paused}), do: gettext("Paused")
  defp change_text(%{kind: :resumed}), do: gettext("Resumed")
  defp change_text(%{kind: :trusted}), do: gettext("Trusted")
  defp change_text(%{kind: :untrusted}), do: gettext("Not trusted any more")
  defp change_text(%{kind: :removed}), do: gettext("Removed")

  defp change_tone(%{kind: kind}) when kind in [:secret_replaced, :resumed], do: :ok
  defp change_tone(%{kind: :tested, outcome: :answered}), do: :ok
  defp change_tone(%{kind: :tested, outcome: :refused}), do: :bad
  defp change_tone(%{kind: :tested}), do: :warn
  defp change_tone(%{kind: kind}) when kind in [:paused, :trusted], do: :warn
  defp change_tone(%{kind: :removed}), do: :bad
  defp change_tone(_change), do: :n

  defp who(%{by_id: id}, %{id: id}) when not is_nil(id), do: gettext("by you")
  defp who(%{by_text: text}, _user) when is_binary(text), do: gettext("by {$who}", who: text)
  defp who(_change, _user), do: gettext("by itself")

  defp dot(:ok), do: "bg-[#1f9d6b]"
  defp dot(:warn), do: "bg-[#d99a2b]"
  defp dot(:bad), do: "bg-[#c8546d]"
  defp dot(_none), do: "bg-[#a8a5a0]"

  defp bar(value, peak), do: round(value / max(peak, 1) * 84)

  defp hour_labels(first, zone) do
    for ahead <- [0, 6, 12, 18] do
      first |> DateTime.add(ahead, :hour) |> Words.local(zone) |> Calendar.strftime("%H:00")
    end ++ [gettext("now")]
  end

  defp last_note(%{last_used_at: nil}, _used), do: gettext("nothing yet")

  defp last_note(_connection, %{workflows: [%{last_call_at: %DateTime{}, name: name} | _rest]}),
    do: gettext("by {$name}", name: name)

  defp last_note(_connection, _used), do: nil

  # The newest call of all its kinds, or the refusal itself when no call of it is kept any more.
  defp latest_text(%{at: at} = call, _connection, zone),
    do:
      gettext("{$result}, at {$time}. The answer itself is not kept.",
        result: result_text(call),
        time: ConnectionCells.when_text(at, zone)
      )

  defp latest_text(nil, %{refused_at: at}, zone),
    do:
      gettext("Refused with 401 or 403 at {$time}. The answer itself is not kept.",
        time: ConnectionCells.when_text(at, zone)
      )

  defp refused_note(%{health: :refused, refused_at: at}, _numbers, zone),
    do: gettext("refused since {$time}", time: ConnectionCells.when_text(at, zone))

  defp refused_note(_connection, %{refused_today: refused}, _zone) when refused > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 refused today}}\n* {{{$count} refused today}}",
        count: refused
      )

  defp refused_note(_connection, _numbers, _zone), do: gettext("none refused")

  defp call_title(%{source: :test}), do: gettext("A test")
  defp call_title(%{workflow_name: name}) when is_binary(name), do: name
  defp call_title(_call), do: gettext("A step")

  defp who_text(%{source: :test, by_email: email}) when is_binary(email),
    do: gettext("A test by {$who}", who: MishkaAutomation.People.display(email))

  defp who_text(%{source: :test}), do: gettext("A test")

  defp who_text(%{workflow_name: name, run_number: number}) when is_binary(name) do
    case number do
      nil -> name
      number -> gettext("{$name}, run \#{$number}", name: name, number: number)
    end
  end

  defp who_text(_call), do: gettext("A run that was removed")

  defp what_text(%{method: nil}), do: gettext("Its secret was opened; nothing was sent")
  defp what_text(%{method: method, path: path}), do: "#{method} #{path}"

  defp result_text(%{outcome: :answered, status: nil}), do: gettext("it opens")

  defp result_text(%{outcome: :answered, status: status, ms: ms}) when is_integer(ms),
    do: gettext("{$status}, {$ms} ms", status: status, ms: ms)

  defp result_text(%{outcome: :answered, status: status}), do: to_string(status)

  defp result_text(%{outcome: :refused, status: status}),
    do: gettext("{$status}, refused", status: status)

  defp result_text(%{outcome: :failed, status: status}) when is_integer(status),
    do: gettext("{$status}, failed", status: status)

  defp result_text(%{outcome: :failed}), do: gettext("no answer")

  defp ends(nil), do: gettext("never")

  defp ends(at) do
    case DateTime.diff(at, DateTime.utc_now(), :day) do
      days when days < 0 ->
        gettext("ended")

      0 ->
        gettext("today")

      days ->
        gettext(
          ".input {$count :number}\n.match $count\none {{in 1 day}}\n* {{in {$count} days}}",
          count: days
        )
    end
  end

  defp ends_note(nil, _zone), do: gettext("the secret has no end date")
  defp ends_note(at, zone), do: day(at, zone) <> ". " <> gettext("We warn 7 days before.")

  defp ago(nil), do: gettext("never yet")

  defp ago(at), do: WorkflowParts.ago(at)

  # A day and a clock time, said in the time zone of the connection's site.
  defp day(nil, _zone), do: ""
  defp day(at, zone), do: Localized.date(at, :yMMMd, time_zone: zone)

  defp clock(nil, _zone), do: ""
  defp clock(at, zone), do: at |> Words.local(zone) |> Calendar.strftime("%H:%M")
end
