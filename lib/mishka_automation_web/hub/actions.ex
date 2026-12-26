# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Actions do
  @moduledoc """
  What the MCP hub pages' head buttons do (`MishkaAutomation.Hooks.HubPage`), each called with the
  page's socket and the press's params, answering the socket.

  The hub page (#181): `new_key/2` opens the "New access key" window (a gervaz form of
  `MishkaAutomation.HubClient`, `:issue` or `:master_issue`), `add_server/2` the "Add a server"
  window (a gervaz form of `MishkaAutomation.HubServer`, `:add` or `:master_add`).

  MCPs (#188), from the hub page's "Made here" rows (with the row's `"id"`) and from One MCP's
  head (its `mcp`): `new_mcp/2` opens the New MCP window (`MishkaAutomationWeb.Hub.McpWindow`),
  `edit_mcp/2` the same window on the page's MCP, `new_mcp_key/2` the New access key window
  on it, `pause_mcp/2` pauses it at once with Undo,
  `resume_mcp/2` resumes it, `ask_remove_mcp/2` asks why, saying how many live keys and sign-ins
  it ends, before `remove_mcp/3` archives it (the page's `hub_mcp_remove`); under Archived,
  `restore_mcp/2` brings one back paused and `ask_permanent_destroy_mcp/2` asks before
  `permanent_destroy_mcp/2` deletes it permanently (`hub_mcp_permanent_destroy`), for the hub's
  manage area on its own site and for a master on any site. The page hears the change on
  `MishkaAutomation.Topics.hub_mcps/1`.

  A built-in MCP (#198, ADR 0028), from its card on the hub page (with the card's `"key"`) and from
  its own page's head (its `view`): `ask_group_off/2` asks before it is turned off, saying how many
  live keys and sign-ins of the site wait (the page's `hub_group_off`), `group_on/2` turns it on at
  once, and `switch_group/3` does either through `MishkaAutomation.switch_hub_group/3`. It is
  never deleted: it is code, and would be back after a restart. The page hears the change on the
  settings topics (`{:automation_settings, site_id, key}`).

  One client (#67): `change_scope/2` opens the "Change what it may call" window
  (`MishkaAutomation.Hub.Page.ScopeForm`), `ask_rotate/2` asks before it gives the key a new one
  (the page's `hub_do_rotate`), `ask_end_agent/2` asks before an agent's sign-in ends
  (`hub_do_end_sign_in`), `connect_again/2` opens a key made afresh from a revoked one,
  `ask_revoke/2` asks why before it ends the client for good (the
  page's `hub_do_revoke`).

  One person's Agent access (#176, #182): `person_access/2` answers the part's presses, asking
  why before a client is revoked, asking before a sign-in at an outside server ends, and asking
  before the person is taken off an MCP's list (owner item 5); the question's answer comes back
  to it through the page's `part_<key>` event.

  An MCP's list, from One MCP's People tab and from a person's Agent access: `person_off/3`
  takes a person off with Undo, `person_back/3` puts them back, as the reader.

  One outside server (#66): `sign_in/2` sends the person to sign in there, `check_server/2` and
  `refresh_server/2` ask the server now, `pick_tools/2` opens the window over an API's operations, `edit_server/2` opens the server's form, `ask_pause/2`
  asks before it pauses (the page's `hub_do_pause`), `resume_server/2` resumes it, and
  `ask_remove/2` asks why before it removes it (the page's `hub_do_remove`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3, update: 3]

  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomation.{HubClient, HubMcp, HubMcpPerson, HubServer, HubSignIn}
  alias MishkaAutomationWeb.Hub.{McpWindow, PickWindow}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @person_part "automation.person.agent_access"

  @doc "The window of a new access key, made afresh."
  @spec new_key(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_key(socket, _params) do
    socket
    |> assign(:making_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-key-window")
  end

  @doc "The window of a new outside server, made afresh (#183)."
  @spec add_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def add_server(socket, _params) do
    socket
    |> assign(:adding_server?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-window")
  end

  @doc "The New MCP window, made afresh."
  @spec new_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_mcp(socket, _params) do
    socket
    |> assign(:mcp_form, :new)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(McpWindow.id())
  end

  @doc "The Edit window of the page's MCP (One MCP's `mcp`)."
  @spec edit_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit_mcp(%{assigns: %{mcp: %HubMcp{}}} = socket, _params) do
    socket
    |> assign(:mcp_form, :edit)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(McpWindow.id())
  end

  def edit_mcp(socket, _params), do: socket

  @doc "The New access key window on the page's MCP (One MCP's `view`): its site and its key picked."
  @spec new_mcp_key(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_mcp_key(socket, _params) do
    socket
    |> assign(:making_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-key-window")
  end

  @doc """
  Pauses an MCP at once, with Undo: its address answers 404 and its keys wait. The MCP is read
  fresh, so a second press, or a press in another tab, on one already paused does nothing.
  """
  @spec pause_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def pause_mcp(socket, params) do
    case mcp_act(socket, params, :pause) do
      :already ->
        socket

      {:ok, mcp} ->
        Toast.push(
          socket,
          :ok,
          gettext("\"{$name}\" is paused. Its keys wait until it is resumed.", name: mcp.name),
          undo: {:hub_mcp_resume, mcp.id}
        )

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be paused."))
    end
  end

  @doc "Resumes a paused MCP: its keys work again. On one not paused, read fresh, it does nothing."
  @spec resume_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def resume_mcp(socket, params) do
    case mcp_act(socket, params, :resume) do
      :already ->
        socket

      {:ok, mcp} ->
        socket
        |> drop_undo({:hub_mcp_resume, mcp.id})
        |> Toast.push(
          :ok,
          gettext("\"{$name}\" is resumed. Its keys work again.", name: mcp.name)
        )

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be resumed."))
    end
  end

  @doc """
  Asks why before an MCP is removed, saying how many live keys and sign-ins go with it; the answer
  is the page's `hub_mcp_remove` with the MCP's `"id"` and the `"reason"`.
  """
  @spec ask_remove_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_remove_mcp(socket, params) do
    case the_mcp(socket, params) do
      {:ok, mcp} ->
        {:ok, numbers} = Numbers.by_group(mcp.site_id, [mcp.key])
        keys = get_in(numbers, [mcp.key, :keys]) || 0

        confirm = [
          title: gettext("Archive \"{$name}\"?", name: mcp.name),
          body:
            gettext(
              ".input {$count :number}\n.match $count\none {{Its address stops answering at once, and its 1 live key or sign-in is revoked. It waits under Archived, where it can be restored; its calls stay in the log.}}\n* {{Its address stops answering at once, and its {$count} live keys and sign-ins are revoked. It waits under Archived, where it can be restored; its calls stay in the log.}}",
              count: keys
            ),
          tone: :danger,
          confirm_label: gettext("Archive it"),
          reason: [
            label: gettext("Why"),
            placeholder: gettext("We stopped using it"),
            required: true
          ]
        ]

        Ask.ask(socket, confirm, mcp, "hub_mcp_remove", %{"id" => mcp.id})

      {:error, _error} ->
        Toast.push(socket, :error, gettext("This MCP could not be read."))
    end
  end

  @doc "Archives the MCP `id` with `why`: every live key and sign-in on it is revoked."
  @spec remove_mcp(Phoenix.LiveView.Socket.t(), String.t(), String.t() | nil) ::
          {:ok | :error, Phoenix.LiveView.Socket.t()}
  def remove_mcp(socket, id, why) do
    user = socket.assigns.current_user

    result =
      with {:ok, mcp} <- read_mcp(user, id) do
        mcp
        |> Ash.Changeset.for_destroy(:remove, %{why: why && String.trim(why)},
          actor: user,
          tenant: mcp.site_id
        )
        |> Ash.destroy(return_destroyed?: true)
      end

    case result do
      {:ok, mcp} ->
        {:ok,
         Toast.push(
           socket,
           :ok,
           gettext("\"{$name}\" is archived. Its keys stopped. It waits under Archived.",
             name: mcp.name
           )
         )}

      {:error, _error} ->
        {:error,
         Toast.push(socket, :error, gettext("It could not be removed. Say why, then try again."))}
    end
  end

  @doc "Brings the archived MCP `id` back, paused; its revoked keys stay revoked."
  @spec restore_mcp(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def restore_mcp(socket, %{"id" => id}) do
    user = socket.assigns.current_user

    result =
      with {:ok, mcp} <- read_deleted(user, id) do
        mcp
        |> Ash.Changeset.for_update(:restore, %{}, actor: user, tenant: mcp.site_id)
        |> Ash.update()
      end

    case result do
      {:ok, mcp} ->
        Toast.push(
          socket,
          :ok,
          gettext("\"{$name}\" is back, paused. Resume it, then make new keys for it.",
            name: mcp.name
          )
        )

      {:error, _error} ->
        Toast.push(
          socket,
          :error,
          gettext("It could not be restored. Another MCP may hold its address now.")
        )
    end
  end

  @doc """
  Asks before the archived MCP `id` is deleted permanently; the answer is the page's
  `hub_mcp_permanent_destroy` with its `"id"`.
  """
  @spec ask_permanent_destroy_mcp(Phoenix.LiveView.Socket.t(), map()) ::
          Phoenix.LiveView.Socket.t()
  def ask_permanent_destroy_mcp(socket, %{"id" => id}) do
    case read_deleted(master(socket.assigns.current_user), id) do
      {:ok, mcp} ->
        confirm = [
          title: permanent_title(mcp),
          body:
            gettext(
              "This cannot be taken back. Its list of people goes with it; its calls stay in the log."
            ),
          tone: :danger,
          confirm_label: gettext("Delete permanently")
        ]

        Ask.ask(socket, confirm, mcp, "hub_mcp_permanent_destroy", %{"id" => mcp.id})

      {:error, _error} ->
        Toast.push(socket, :error, gettext("This MCP could not be read."))
    end
  end

  @doc """
  Deletes the archived MCP `id` permanently: a master of any site, on All sites or with a site
  picked (they act as the master they are, `MishkaCmsCore.Accounts.AdminSite.master?/1`), or the
  hub's manage area of its own site; another site's MCP is not found.
  """
  @spec permanent_destroy_mcp(Phoenix.LiveView.Socket.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def permanent_destroy_mcp(socket, id) do
    user = master(socket.assigns.current_user)

    result =
      with {:ok, mcp} <- read_deleted(user, id) do
        mcp
        |> permanent_destroy(user)
        |> Ash.destroy(return_destroyed?: true)
      end

    case result do
      {:ok, mcp} ->
        Toast.push(socket, :ok, gettext("\"{$name}\" is deleted permanently.", name: mcp.name))

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be deleted permanently."))
    end
  end

  # A master reads every site's archived MCPs, so the question names the MCP's site.
  defp permanent_title(mcp) do
    case MishkaAutomationWeb.Helpers.site_name(mcp) do
      nil ->
        gettext("Permanently delete \"{$name}\"?", name: mcp.name)

      site ->
        gettext("Permanently delete \"{$name}\" of {$site}?", name: mcp.name, site: site)
    end
  end

  defp permanent_destroy(mcp, %{site_id: nil} = master),
    do: Ash.Changeset.for_destroy(mcp, :master_permanent_destroy, %{}, actor: master)

  defp permanent_destroy(mcp, user),
    do: Ash.Changeset.for_destroy(mcp, :permanent_destroy, %{}, actor: user, tenant: user.site_id)

  defp master(user) do
    case AdminSite.master?(user) do
      true -> %{user | site_id: nil}
      false -> user
    end
  end

  defp read_deleted(%{site_id: nil} = user, id),
    do: Ash.get(HubMcp, id, action: :master_get_archived, actor: user, load: [:site])

  defp read_deleted(user, id),
    do: Ash.get(HubMcp, id, action: :archived, actor: user, tenant: user.site_id)

  @doc "The MCP `id` as `user` may read it: a master's of any site, else their own site's."
  @spec read_mcp(map(), String.t()) :: {:ok, HubMcp.t()} | {:error, term()}
  def read_mcp(%{site_id: nil} = user, id),
    do: Ash.get(HubMcp, id, action: :master_get, actor: user)

  def read_mcp(user, id), do: Ash.get(HubMcp, id, actor: user, tenant: user.site_id)

  defp the_mcp(socket, %{"id" => id}) when is_binary(id),
    do: read_mcp(socket.assigns.current_user, id)

  defp the_mcp(%{assigns: %{mcp: %HubMcp{} = mcp}}, _params), do: {:ok, mcp}
  defp the_mcp(_socket, _params), do: {:error, :not_here}

  defp mcp_act(socket, params, action) do
    user = socket.assigns.current_user

    with {:ok, %{id: id}} <- the_mcp(socket, params),
         {:ok, mcp} <- read_mcp(user, id) do
      act(mcp, action, user)
    end
  end

  defp act(%HubMcp{paused_at: nil}, :resume, _user), do: :already
  defp act(%HubMcp{paused_at: %DateTime{}}, :pause, _user), do: :already

  defp act(mcp, action, user) do
    mcp
    |> Ash.Changeset.for_update(action, %{}, actor: user, tenant: mcp.site_id)
    |> Ash.update()
  end

  @doc """
  Asks before the built-in MCP of the press (`"key"`) or of the page (`view`) is turned off, saying
  what stops: on one site its live keys and sign-ins (two reads); on All sites every site that
  does not set its own. The answer is the page's `hub_group_off` with the `"key"`.
  """
  @spec ask_group_off(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_group_off(socket, params) do
    case group_key(socket, params) do
      nil ->
        socket

      key ->
        confirm = [
          title: gettext("Turn off \"{$name}\"?", name: Facts.group_label(key)),
          body: group_off_text(socket.assigns.current_user.site_id, key),
          tone: :danger,
          confirm_label: gettext("Turn it off")
        ]

        Ask.ask(socket, confirm, nil, "hub_group_off", %{"key" => key})
    end
  end

  defp group_off_text(nil, key) do
    gettext(
      "On every site that does not set its own, /mcp/{$path} stops answering at once and its keys and sign-ins wait. Nothing is deleted: turn it on again and they work. Pick a site to see its keys.",
      path: Facts.group_path(key)
    )
  end

  defp group_off_text(site_id, key) do
    {:ok, numbers} = Numbers.by_group(site_id, [key])

    gettext(
      ".input {$count :number}\n.match $count\none {{/mcp/{$path} stops answering at once, and its 1 live key or sign-in waits. Nothing is deleted: turn it on again and it works.}}\n* {{/mcp/{$path} stops answering at once, and its {$count} live keys and sign-ins wait. Nothing is deleted: turn it on again and they work.}}",
      count: numbers |> Map.fetch!(key) |> Map.fetch!(:keys),
      path: Facts.group_path(key)
    )
  end

  @doc "Turns the built-in MCP of the press (`\"key\"`) or of the page (`view`) on at once."
  @spec group_on(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def group_on(socket, params) do
    case group_key(socket, params) do
      nil -> socket
      key -> switch_group(socket, key, false)
    end
  end

  @doc """
  Turns the built-in MCP `key` off (`off` true) or on for the page's site, or for every site for a
  master on All sites, as the page's person: refused without the hub's manage area, on another
  site, or for the group new keys start on, each with its sentence.
  """
  @spec switch_group(Phoenix.LiveView.Socket.t(), String.t(), boolean()) ::
          Phoenix.LiveView.Socket.t()
  def switch_group(socket, key, off) when is_binary(key) and is_boolean(off) do
    user = socket.assigns.current_user

    case MishkaAutomation.switch_hub_group(key, off, actor: user, tenant: user.site_id) do
      {:ok, _line} -> Toast.push(socket, :ok, switched_text(off, Facts.group_label(key)))
      {:error, error} -> Toast.push(socket, :error, switch_refusal(error))
    end
  end

  defp switched_text(true, name),
    do: gettext("\"{$name}\" is off. Its keys wait until it is turned on.", name: name)

  defp switched_text(false, name),
    do: gettext("\"{$name}\" is on. Its keys work again.", name: name)

  defp switch_refusal(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]})
       when is_binary(message),
       do: MishkaGervaz.Errors.extract_error_message(error)

  defp switch_refusal(_error), do: gettext("You may not turn MCPs off or on here.")

  defp group_key(_socket, %{"key" => key}) when is_binary(key), do: key
  defp group_key(%{assigns: %{view: %{built_in?: true, key: key}}}, _params), do: key
  defp group_key(_socket, _params), do: nil

  @doc "The window that changes a client's group, read only and calls a minute, with a reason."
  @spec change_scope(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def change_scope(socket, _params) do
    socket
    |> assign(:scoping?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-scope-window")
  end

  @doc """
  Asks before the client's key is rotated: the old key stops at once, or keeps working for the
  site's minutes (`MishkaAutomation.Hub.Settings.rotate_overlap_minutes/1`), which the question
  says.
  """
  @spec ask_rotate(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_rotate(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title: gettext("Rotate the key of \"{$name}\"?", name: client.name),
      body: rotate_body(HubSettings.rotate_overlap_minutes(client.site_id)),
      confirm_label: gettext("Rotate it")
    ]

    Ask.ask(socket, confirm, client, "hub_do_rotate", %{"id" => client.id})
  end

  @doc """
  Asks before the client's key is rotated with the old key stopped at once, whatever the site
  keeps it for: the way for a key that leaked (`rotate_now`, shown while the site keeps old keys).
  """
  @spec ask_rotate_now(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_rotate_now(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title:
        gettext("Rotate the key of \"{$name}\" and stop the old one now?", name: client.name),
      body: rotate_body(0),
      tone: :danger,
      confirm_label: gettext("Rotate and stop it")
    ]

    Ask.ask(socket, confirm, client, "hub_do_rotate", %{"id" => client.id, "overlap" => "0"})
  end

  defp rotate_body(0),
    do:
      gettext(
        "It gets a new key, shown once. The old key stops at once and cannot be taken back: whatever uses it must take the new one."
      )

  defp rotate_body(minutes),
    do:
      gettext(
        ".input {$minutes :number}\n.match $minutes\none {{It gets a new key, shown once. The old key keeps working for 1 more minute, then stops.}}\n* {{It gets a new key, shown once. The old key keeps working for {$minutes} more minutes, then stops.}}",
        minutes: minutes
      )

  @doc "Asks why before the client is revoked: it ends for good, never undone."
  @spec ask_revoke(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_revoke(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title: gettext("Revoke \"{$name}\"?", name: client.name),
      body:
        gettext(
          "It ends for good and cannot be taken back. Its next call is refused. Its calls stay in the log."
        ),
      tone: :danger,
      confirm_label: gettext("Revoke it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The script that used it is gone"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, client, "hub_do_revoke", %{"id" => client.id})
  end

  @doc """
  Asks before the agent's sign-in is ended (#182): its tokens end now, and the agent signs in again
  to connect (the page's `hub_do_end_sign_in`).
  """
  @spec ask_end_agent(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_end_agent(%{assigns: %{client: client}} = socket, _params) do
    confirm = [
      title: gettext("End the sign-in of \"{$name}\"?", name: client.name),
      body:
        gettext(
          "The agent stops at once and its tokens end now. To connect again, its person signs in again from the agent."
        ),
      tone: :danger,
      confirm_label: gettext("End it")
    ]

    Ask.ask(socket, confirm, client, "hub_do_end_sign_in", %{"id" => client.id})
  end

  @doc """
  Lets a revoked client connect again (#182). A revoked client is never brought back: a key opens
  the New access key window filled from it (`MishkaAutomationWeb.Hub.KeyWindow.from/1`); an agent
  is told that its person signs in again from the agent.
  """
  @spec connect_again(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def connect_again(%{assigns: %{client: %{kind: :key}}} = socket, _params) do
    socket
    |> assign(:making_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(MishkaAutomationWeb.Hub.KeyWindow.id())
  end

  def connect_again(socket, _params),
    do:
      Toast.push(
        socket,
        :info,
        gettext(
          "An ended sign-in is not brought back. The agent connects again when its person signs in again from the agent."
        )
      )

  @doc "Sends the person to sign in at the page's server with their own account."
  @spec sign_in(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def sign_in(%{assigns: %{server: server}} = socket, _params),
    do:
      Phoenix.LiveView.redirect(socket,
        to: MishkaAutomationWeb.Routes.hub_server_sign_in_path(server.id)
      )

  @doc "Asks the page's server now whether it answers."
  @spec check_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def check_server(socket, _params), do: server_now(socket, :check)

  @doc "Reads the page's server's tools again now."
  @spec refresh_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def refresh_server(socket, _params), do: server_now(socket, :refresh)

  @doc """
  Asks the server `id` of the hub page's list now whether it answers, for the reader (one read of
  the server as them), and says what it answered.
  """
  @spec check_listed(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def check_listed(%{assigns: %{current_user: user}} = socket, id) when is_binary(id) do
    case read_server(user, id) do
      {:ok, server} ->
        {new_socket, _done} = ask_server(socket, server, :check)
        new_socket

      {:error, _gone} ->
        Toast.push(socket, :error, gettext("The server could not be asked now."))
    end
  end

  defp read_server(%{site_id: nil} = user, id),
    do: Ash.get(HubServer, id, action: :master_get, actor: user)

  defp read_server(user, id),
    do: Ash.get(HubServer, id, actor: user, tenant: user.site_id)

  defp server_now(%{assigns: %{server: server}} = socket, action) do
    case ask_server(socket, server, action) do
      {new_socket, nil} -> new_socket
      {new_socket, done} -> assign(new_socket, :server, done)
    end
  end

  defp ask_server(%{assigns: %{current_user: user}} = socket, server, action) do
    result =
      server
      |> Ash.Changeset.for_update(action, %{}, actor: user, tenant: server.site_id)
      |> Ash.update()

    case result do
      {:ok, %{last_error: nil} = done} ->
        {Toast.push(socket, tone(done), answered(action, server, done)), done}

      {:ok, done} ->
        {Toast.push(socket, :error, done.last_error), done}

      {:error, _error} ->
        {Toast.push(socket, :error, gettext("The server could not be asked now.")), nil}
    end
  end

  defp tone(%{health: :slow}), do: :warn
  defp tone(_answers), do: :ok

  # What the server said: how long it took, or that it is back; and what a new read of its tools
  # changed on the hub.
  defp answered(:check, %{health: :unreachable}, done),
    do:
      gettext(
        ~s(.input {$count :number}\n.match $count\none {{"{$name}" answers again. Its 1 tool is back on the hub.}}\n* {{"{$name}" answers again. Its {$count} tools are back on the hub.}}),
        name: done.name,
        count: length(done.tools)
      )

  defp answered(:check, _before, %{last_ms: ms} = done) when is_integer(ms),
    do: gettext("\"{$name}\" answered in {$ms :number} ms.", name: done.name, ms: ms)

  defp answered(:check, _before, done), do: gettext("\"{$name}\" answers.", name: done.name)

  defp answered(:refresh, before, done) do
    read =
      gettext(
        ~s(.input {$count :number}\n.match $count\none {{The hub read 1 tool from "{$name}".}}\n* {{The hub read {$count} tools from "{$name}".}}),
        name: done.name,
        count: length(done.tools)
      )

    read <> " " <> changed_text(by_name(before.tools), by_name(done.tools))
  end

  defp by_name(tools), do: Map.new(tools || [], &{&1["name"], &1})

  defp changed_text(same, same), do: gettext("Nothing changed.")

  defp changed_text(before, now) do
    new = now |> Map.drop(Map.keys(before)) |> map_size()
    gone = before |> Map.drop(Map.keys(now)) |> map_size()
    other = Enum.count(now, fn {name, tool} -> Map.get(before, name, tool) != tool end)

    [
      new > 0 && gettext("{$count :number} new", count: new),
      gone > 0 && gettext("{$count :number} gone", count: gone),
      other > 0 && gettext("{$count :number} changed", count: other)
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(", ")
    |> Kernel.<>(".")
  end

  @doc "The window that gives the page's server a new shared key (`MishkaAutomation.Hub.Page.ServerKeyForm`)."
  @spec rotate_server_key(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def rotate_server_key(socket, _params) do
    socket
    |> assign(:rotating_key?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-key-window")
  end

  @doc "The window of the page's server's limits alone (`MishkaAutomation.Hub.Page.ServerLimitsForm`)."
  @spec change_limits(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def change_limits(socket, _params) do
    socket
    |> assign(:limiting?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-limits-window")
  end

  @doc "The window that picks which operations of the page's API are tools (`MishkaAutomationWeb.Hub.PickWindow`)."
  @spec pick_tools(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def pick_tools(socket, _params) do
    socket
    |> assign(:picking?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open(PickWindow.id())
  end

  @doc "The window that changes the page's server."
  @spec edit_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def edit_server(socket, _params) do
    socket
    |> assign(:editing?, true)
    |> update(:form_round, &(&1 + 1))
    |> Windows.open("hub-server-window")
  end

  # The toast that still offers `undo` goes: what it would take back is done by hand.
  defp drop_undo(%{assigns: %{gervaz_toasts: toasts}} = socket, undo) do
    toasts
    |> Enum.filter(&(&1.undo == undo))
    |> Enum.reduce(socket, &Toast.dismiss(&2, &1.id))
  end

  @doc "Asks before the page's server is paused: its tools leave the hub until it is resumed."
  @spec ask_pause(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_pause(%{assigns: %{server: server}} = socket, _params) do
    confirm = [
      title: gettext("Pause \"{$name}\"?", name: server.name),
      body:
        gettext(
          "Its tools leave the hub until you turn it on again. A call to one of them is refused at once, and a run that needs one stops there."
        ),
      confirm_label: gettext("Pause it"),
      reason: [label: gettext("Why"), placeholder: gettext("It answers wrongly today")]
    ]

    Ask.ask(socket, confirm, server, "hub_do_pause", %{"id" => server.id})
  end

  @doc "Resumes the page's server: the hub reads its tools again."
  @spec resume_server(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def resume_server(%{assigns: %{server: server, current_user: user}} = socket, _params) do
    result =
      server
      |> Ash.Changeset.for_update(:resume, %{}, actor: user, tenant: server.site_id)
      |> Ash.update()

    case result do
      {:ok, done} ->
        socket
        |> assign(:server, done)
        |> drop_undo({:hub_resume, done.id})
        |> Toast.push(
          :ok,
          gettext("\"{$name}\" is on again. The hub reads its tools now.", name: done.name)
        )

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be resumed."))
    end
  end

  @doc """
  Asks why before the page's server is removed: its tools and sign-ins go for good. The question
  says how many workflow steps call its tools (one read of the site's workflows).
  """
  @spec ask_remove(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_remove(%{assigns: %{server: server}} = socket, _params) do
    confirm = [
      title: gettext("Remove \"{$name}\"?", name: server.name),
      body:
        gettext(
          "Its tools leave the hub at once, for every agent and workflow. Its key and every person's sign-in there are deleted. Its calls stay in the log. It cannot be taken back."
        ) <> steps_text(server),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("We stopped using it"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, server, "hub_do_remove", %{"id" => server.id})
  end

  defp steps_text(server) do
    with {:ok, %{} = by_server} <- Numbers.server_steps(server.site_id, [server.prefix]),
         %{steps: steps} when steps > 0 <- Map.get(by_server, server.prefix) do
      " " <>
        gettext(
          ".input {$count :number}\n.match $count\none {{1 workflow step uses them and fails until it is changed.}}\n* {{{$count} workflow steps use them and fail until they are changed.}}",
          count: steps
        )
    else
      _none -> ""
    end
  end

  @doc """
  The presses of One person's Agent access (`MishkaAutomationWeb.Hub.PersonAccess`), by `"do"`:
  `"ask_revoke"` asks why before the client `"id"` is revoked, `"revoke"` (the question's answer,
  with its `"reason"`) revokes it; `"ask_end"` asks before the sign-in `"id"` ends, `"end"` ends it;
  `"ask_off"` asks before the list row `"id"` goes, `"off"` takes them off it, and the page keeps
  the person (`kept?`) though that was their only part in Automation, so its Undo stays on hand;
  `"action"` runs a plugin's button (`"key"`). Each reads its row as the person on the page, so
  their policies decide.
  """
  @spec person_access(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def person_access(socket, %{"do" => "ask_revoke", "id" => id}) when is_binary(id) do
    case client(socket.assigns.current_user, id) do
      {:ok, client} ->
        Ask.ask(socket, revoke_question(client), client, "part_" <> @person_part, %{
          "do" => "revoke",
          "id" => client.id
        })

      _not_here ->
        Toast.push(socket, :error, gettext("This client could not be read."))
    end
  end

  def person_access(socket, %{"do" => "revoke", "id" => id, "reason" => why})
      when is_binary(id) and is_binary(why) do
    user = socket.assigns.current_user

    result =
      with {:ok, client} <- client(user, id) do
        client
        |> Ash.Changeset.for_update(:revoke, %{why: String.trim(why)},
          actor: user,
          tenant: client.site_id
        )
        |> Ash.update()
      end

    case result do
      {:ok, revoked} ->
        Toast.push(
          socket,
          :ok,
          gettext("\"{$name}\" is revoked. Its next call is refused.", name: revoked.name)
        )

      {:error, _error} ->
        Toast.push(socket, :error, gettext("It could not be revoked. Say why, then try again."))
    end
  end

  def person_access(socket, %{"do" => "ask_end", "id" => id}) when is_binary(id),
    do: ask_end_sign_in(socket, id, "part_" <> @person_part, %{"do" => "end", "id" => id})

  def person_access(socket, %{"do" => "end", "id" => id}) when is_binary(id),
    do: end_sign_in(socket, id)

  def person_access(socket, %{"do" => "ask_off", "id" => id}) when is_binary(id) do
    case read_listed(socket.assigns.current_user, id) do
      {:ok, listed} ->
        Ask.ask(socket, off_question(listed), listed, "part_" <> @person_part, %{
          "do" => "off",
          "id" => listed.id
        })

      _not_here ->
        Toast.push(socket, :error, gettext("They could not be taken off the list."))
    end
  end

  def person_access(socket, %{"do" => "off", "id" => id}) when is_binary(id) do
    socket
    |> Phoenix.Component.assign(:kept?, true)
    |> person_off(socket.assigns.current_user, id)
  end

  def person_access(%{assigns: %{found: %{person: %{id: _id} = person}}} = socket, %{
        "do" => "action",
        "key" => key
      })
      when is_binary(key),
      do: MishkaAutomationWeb.Hub.PersonAccess.run(socket, person, key)

  def person_access(socket, _params), do: socket

  defp off_question(listed) do
    [
      title: gettext("Take them off \"{$name}\"?", name: listed.mcp.name),
      body:
        gettext(
          "Their key on it stops on its next call, and their agents there sign in again to use it. Undo puts them back."
        ),
      tone: :warn,
      confirm_label: gettext("Take off")
    ]
  end

  @doc """
  Takes the person of the list row `id` (`MishkaAutomation.HubMcpPerson`) off their MCP as
  `user`, read as them so their policies decide, with a toast whose Undo sends the page
  `{:toast_undo, {:hub_mcp_person_back, back}}` (`back` for `person_back/3`).
  """
  @spec person_off(Phoenix.LiveView.Socket.t(), map(), String.t()) :: Phoenix.LiveView.Socket.t()
  def person_off(socket, user, id) do
    result =
      with {:ok, listed} <- read_listed(user, id) do
        listed
        |> Ash.Changeset.for_destroy(:remove, %{}, actor: user, tenant: listed.site_id)
        |> Ash.destroy(return_destroyed?: true)
      end

    case result do
      {:ok, listed} ->
        Toast.push(
          socket,
          :ok,
          gettext("Taken off the list. Their key on it stops on its next call."),
          undo: {:hub_mcp_person_back, Map.take(listed, [:site_id, :mcp_id, :user_id])}
        )

      {:error, _error} ->
        Toast.push(socket, :error, gettext("They could not be taken off the list."))
    end
  end

  @doc """
  Puts a person back on an MCP's list as `user` (`back`: its `site_id`, `mcp_id` and `user_id`,
  as `person_off/3` hands the Undo): `:add` on their site, `:master_add` for a master. Answers
  the toast to show, as `{tone, text}`, so a page and a part of a page say the same.
  """
  @spec person_back(map(), map()) :: {:ok | :error, String.t()}
  def person_back(user, %{site_id: site_id, mcp_id: mcp_id, user_id: user_id}) do
    {action, input} =
      case user.site_id do
        nil -> {:master_add, %{site_id: site_id, mcp_id: mcp_id, user_id: user_id}}
        _own -> {:add, %{mcp_id: mcp_id, user_id: user_id}}
      end

    HubMcpPerson
    |> Ash.Changeset.for_create(action, input, actor: user, tenant: site_id)
    |> Ash.create()
    |> case do
      {:ok, _listed} -> {:ok, gettext("They are on the list again.")}
      {:error, _error} -> {:error, gettext("They could not be put back.")}
    end
  end

  defp read_listed(%{site_id: nil} = user, id),
    do: Ash.get(HubMcpPerson, id, action: :master_get, actor: user, load: [:mcp])

  defp read_listed(user, id),
    do: Ash.get(HubMcpPerson, id, actor: user, tenant: user.site_id, load: [:mcp])

  defp revoke_question(client) do
    [
      title: gettext("Revoke \"{$name}\"?", name: client.name),
      body:
        gettext(
          "It ends for good and cannot be taken back. Its next call is refused. Its calls stay in the log."
        ),
      tone: :danger,
      confirm_label: gettext("Revoke it"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The laptop was lost"),
        required: true
      ]
    ]
  end

  defp client(%{site_id: nil} = user, id),
    do: Ash.get(HubClient, id, action: :master_get, actor: user)

  defp client(user, id), do: Ash.get(HubClient, id, actor: user, tenant: user.site_id)

  @doc """
  Asks before the sign-in `id` at an outside server ends (One server's Sign-ins tab, One person's
  Agent access): the person stops seeing its tools and signs in again to get them back. The answer
  runs `run` with `params`.
  """
  @spec ask_end_sign_in(Phoenix.LiveView.Socket.t(), String.t(), String.t(), map()) ::
          Phoenix.LiveView.Socket.t()
  def ask_end_sign_in(socket, id, run, params) do
    case read_sign_in(socket.assigns.current_user, id) do
      {:ok, sign_in} ->
        confirm = [
          title: gettext("End the sign-in of {$who}?", who: who(sign_in)),
          body:
            gettext(
              "{$who} stops seeing the tools of \"{$server}\" and signs in again to get them back. Their tokens there are deleted, so it cannot be taken back.",
              who: who(sign_in),
              server: server_name(sign_in)
            ),
          tone: :danger,
          confirm_label: gettext("End it")
        ]

        Ask.ask(socket, confirm, sign_in, run, params)

      _not_here ->
        Toast.push(socket, :error, gettext("This sign-in could not be read."))
    end
  end

  @doc "Ends the sign-in `id` at an outside server as the person on the page, with a toast."
  @spec end_sign_in(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def end_sign_in(socket, id) do
    user = socket.assigns.current_user

    result =
      with {:ok, sign_in} <- read_sign_in(user, id),
           :ok <-
             sign_in
             |> Ash.Changeset.for_destroy(:end_sign_in, %{},
               actor: user,
               tenant: sign_in.site_id
             )
             |> Ash.destroy() do
        {:ok, sign_in}
      end

    case result do
      {:ok, ended} ->
        Toast.push(
          socket,
          :ok,
          gettext("The sign-in of {$who} at \"{$server}\" ended.",
            who: who(ended),
            server: server_name(ended)
          )
        )

      _error ->
        Toast.push(socket, :error, gettext("The sign-in could not be ended."))
    end
  end

  defp read_sign_in(%{site_id: nil} = user, id),
    do: Ash.get(HubSignIn, id, action: :master_sign_in_list, actor: user)

  defp read_sign_in(user, id),
    do: Ash.get(HubSignIn, id, action: :sign_in_list, actor: user, tenant: user.site_id)

  defp who(sign_in), do: MishkaAutomationWeb.Hub.Cells.who(sign_in)

  defp server_name(%{server: %{name: name}}) when is_binary(name), do: name
  defp server_name(_sign_in), do: gettext("the server")
end
