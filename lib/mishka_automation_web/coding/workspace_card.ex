# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.WorkspaceCard do
  @moduledoc """
  "Workspace rules" of the page Coding agents (#40): the box a new run starts in, the names it may
  reach, and the three rules nobody changes (`MishkaAutomation.Coding.Workspace`). The page keeps
  `hosting?`, whether the window "Add a host" is open.

  Who holds the settings area changes them; anybody else reads them.

  ## Test ids

  `agents-rules`, `agents-box` (and `agents-box-<key>`), `agents-box-needs`, `agents-host` (with
  `data-host`), `agents-host-remove`, `agents-host-add`, `agents-rule`, `coding-host-window`,
  `coding-host-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Coding, Plugins}
  alias MishkaAutomation.Coding.{Checks, Workspace}
  alias MishkaAutomation.Coding.Workspace.HostForm
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @window "coding-host-window"
  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @doc "What a page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, :hosting?, false)

  @doc "What the card shows of `user`'s site (All sites for a master who picked none). Two reads."
  @spec read(map()) :: map()
  def read(%{site_id: site_id}) do
    %{picked: picked, all: boxes} = Workspace.boxes(site_id)

    %{
      box: picked,
      boxes: boxes,
      needs: needs(picked, site_id && Checks.place(site_id)),
      hosts: Workspace.hosts(site_id),
      rounds: Coding.settings(site_id).rounds
    }
  end

  # The server runner says which boxes it has; a box it lacks would leave every check with no result.
  defp needs(_picked, nil), do: nil

  defp needs(picked, %{boxes: boxes}) do
    with false <- picked in List.wrap(boxes),
         {:ok, box} <- Plugins.fetch(:coding_boxes, picked) do
      box.needs()
    else
      _has_it -> nil
    end
  end

  @doc "Whether `user` may change the rules."
  @spec may_change?(map()) :: boolean()
  def may_change?(user), do: AccessPermissions.match?(user, %{}, permissions: @settings)

  @doc "The presses of the card; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("workspace_" <> what, params, %{assigns: %{current_user: user}} = socket) do
    if may_change?(user), do: pressed(what, params, socket), else: socket
  end

  def press(_event, _params, _socket), do: nil

  defp pressed("box", %{"option" => key}, %{assigns: %{current_user: user}} = socket) do
    case Workspace.pick_box(key, user.site_id, user) do
      {:ok, _values} ->
        socket |> look() |> Toast.push(:ok, started_in(key))

      {:error, _why} ->
        Toast.push(socket, :error, gettext("The sandbox was not changed."))
    end
  end

  defp pressed("host_add", _params, socket),
    do: socket |> assign(:hosting?, true) |> Windows.open(@window)

  defp pressed("host_remove", %{"host" => host}, %{assigns: %{current_user: user}} = socket) do
    confirm = [
      title: gettext("Remove {$host} from the list?", host: host),
      body: remove_body(user),
      tone: :danger,
      confirm_label: gettext("Remove it")
    ]

    Ask.ask(socket, confirm, nil, "workspace_host_removed", %{"host" => host})
  end

  defp pressed("host_removed", %{"host" => host}, %{assigns: %{current_user: user}} = socket) do
    case Workspace.refuse(host, user.site_id, user) do
      {:ok, _change} ->
        socket
        |> look()
        |> Toast.push(:ok, gettext("{$host} is refused from the box now.", host: host),
          undo: {:coding_host_back, host}
        )

      {:error, _why} ->
        socket |> look() |> not_changed()
    end
  end

  defp pressed(_other, _params, socket), do: socket

  defp remove_body(%{site_id: nil}),
    do:
      gettext(
        "It goes from the list of every site that did not add it itself. A run that needs it will fail at that call. Runs that are going now keep the old list until they end."
      )

  defp remove_body(_user),
    do:
      gettext(
        "A run that needs it will fail at that call. Runs that are going now keep the old list until they end."
      )

  @doc "Undo of a removed host: it is on the list again, which the activity log says too."
  @spec back(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def back(%{assigns: %{current_user: user}} = socket, host) do
    why = gettext("Put back: it was removed by mistake.")

    case Workspace.allow(host, why, user.site_id, user) do
      {:ok, _change} -> socket |> look() |> Toast.push(:ok, reached(host))
      {:error, _why} -> socket |> look() |> not_changed()
    end
  end

  @doc "A host was added: the window closes and the card shows it."
  @spec added(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def added(socket, host), do: socket |> closed() |> look() |> Toast.push(:ok, reached(host))

  @doc "The window was closed."
  @spec closed(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def closed(socket), do: socket |> Windows.close(@window) |> assign(:hosting?, false)

  defp look(socket), do: assign(socket, :rules, read(socket.assigns.current_user))

  defp not_changed(socket),
    do:
      Toast.push(
        socket,
        :error,
        gettext("Nothing was changed. The list may have changed meanwhile.")
      )

  defp reached(host), do: gettext("{$host} may be reached from the box now.", host: host)

  defp started_in(key) do
    label =
      Enum.find_value(Plugins.infos(:coding_boxes), key, &(&1.key == key && &1.label))

    gettext("A new run starts in the box \"{$box}\" now. Runs that are going keep their box.",
      box: label
    )
  end

  attr(:rules, :map, default: nil, doc: "`read/1`'s answer, nil while it is read")
  attr(:user, :map, required: true)

  @doc "The card; nothing until its first read."
  def card(assigns) do
    assigns = assign(assigns, :change?, may_change?(assigns.user))

    ~H"""
    <Components.card
      :if={@rules}
      icon="shield"
      title={gettext("Workspace rules")}
      sub={card_sub(@user)}
      testid="agents-rules"
    >
      <h3 class="m-0 mb-1.5 text-[12px] font-bold text-[#17161a]">
        {gettext("Sandbox for a new run")}
      </h3>
      <Components.segmented
        :if={@change?}
        options={for box <- @rules.boxes, do: %{value: box.key, label: box.label}}
        value={@rules.box}
        event="workspace_box"
        label={gettext("Sandbox for a new run")}
        testid="agents-box"
      />
      <Components.chip :if={!@change?} testid="agents-box">
        {Enum.find_value(@rules.boxes, @rules.box, &(&1.key == @rules.box && &1.label))}
      </Components.chip>
      <p
        :if={@rules.needs}
        class="mt-1.5 mb-0 text-[11.5px] font-bold text-[#8a5a00]"
        data-testid="agents-box-needs"
      >
        {gettext("The server runner of this site has no such box, so its checks have no result.")}
        {@rules.needs}
      </p>
      <p class="mt-1.5 mb-0 text-[11px] font-medium text-[#6f6d68]">
        {gettext(
          "Untrusted work, such as a pull request from outside, always runs in gVisor or a microVM."
        )}
      </p>

      <h3 class="mt-3.5 mb-1.5 text-[12px] font-bold text-[#17161a]">
        {gettext("Network it may reach")}
      </h3>
      <p
        class="mt-0 mb-1.5 text-[11px] font-medium text-[#6f6d68]"
        data-testid="agents-hosts-note"
      >
        {gettext(
          "An agent can send the code it works on to every host in this list, so keep it short."
        )}
      </p>
      <div class="flex max-h-[220px] flex-wrap gap-[5px] overflow-y-auto">
        <span
          :for={host <- @rules.hosts}
          class={[
            "inline-flex max-w-full items-center gap-1 rounded-[7px] border border-[#cfe9dc] bg-[#edf7f1] py-[3px] ps-2 text-[11px] font-semibold text-[#177a53]",
            (@change? && "pe-[3px]") || "pe-2"
          ]}
          data-testid="agents-host"
          data-host={host}
        >
          <span class="min-w-0 break-all">{host}</span>
          <button
            :if={@change?}
            type="button"
            class="inline-flex size-4 cursor-pointer items-center justify-center rounded-[5px] border-0 bg-transparent p-0 text-[#177a53] max-[640px]:size-7"
            aria-label={gettext("Remove {$host}", host: host)}
            phx-click="workspace_host_remove"
            phx-value-host={host}
            data-testid="agents-host-remove"
          >
            <Components.glyph name="x" size={10} />
          </button>
        </span>
        <button
          :if={@change?}
          type="button"
          class="inline-flex cursor-pointer items-center rounded-[7px] border border-dashed border-[#d9d6ee] bg-white px-2 py-[3px] text-[11px] font-semibold text-[#4f4bcc]"
          phx-click="workspace_host_add"
          data-testid="agents-host-add"
        >
          {gettext("+ Add a host")}
        </button>
        <span class="inline-flex items-center rounded-[7px] border border-[#f0d5dc] bg-[#fbeef1] px-2 py-[3px] text-[11px] font-semibold text-[#a23a52]">
          {gettext("everything else refused")}
        </span>
      </div>

      <ul class="mt-3.5 mb-0 flex list-none flex-col gap-2 p-0">
        <li
          :for={rule <- fixed(@rules.rounds)}
          class="flex items-start gap-2.5"
          data-testid="agents-rule"
        >
          <span class={[
            "flex size-[26px] flex-none items-center justify-center rounded-[8px]",
            rule.tone
          ]}>
            <Components.glyph name={rule.icon} size={13} />
          </span>
          <span class="min-w-0">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{rule.title}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{rule.text}</span>
          </span>
        </li>
      </ul>
    </Components.card>
    """
  end

  defp card_sub(%{site_id: nil}),
    do:
      gettext(
        "A branch for each run, in a box it cannot leave. What you change here holds for every site that did not change it itself."
      )

  defp card_sub(_user),
    do:
      gettext(
        "A branch for each run, in a box it cannot leave. These are the defaults of this site."
      )

  defp fixed(rounds) do
    [
      %{
        icon: "key",
        tone: "bg-[#fbf0e3] text-[#8a5a00]",
        title: gettext("Secrets never enter the box"),
        text: gettext("The checks get the files of the repository and no key of this site.")
      },
      %{
        icon: "loop",
        tone: "bg-[#eeedfb] text-[#4f4bcc]",
        title: gettext("A crash loses nothing"),
        text:
          gettext("A round of checks whose machine went away is sent again, three times in all.")
      },
      %{
        icon: "warn",
        tone: "bg-[#fbeef1] text-[#a23a52]",
        title:
          gettext(
            ".input {$count :number}\n.match $count\n0 {{No fix round}}\none {{At most one fix round}}\n* {{At most {$count} fix rounds}}",
            count: rounds
          ),
        text: gettext("Then it stops and hands the task to a person.")
      }
    ]
  end

  defp window_sub(%{site_id: nil}),
    do:
      gettext(
        "You are on All sites: the box of every site may reach it, except where a site removed it. Everything that is not on the list is refused from inside the box."
      )

  defp window_sub(_user),
    do: gettext("Everything that is not on this list is refused from inside the box.")

  attr(:hosting?, :boolean, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  @doc "The window \"Add a host the box may reach\"."
  def window(assigns) do
    assigns = assign(assigns, form_id: "coding-host-form-#{assigns.round}", resource: HostForm)

    ~H"""
    <UIAdapter.window
      :if={@hosting?}
      id="coding-host-window"
      icon="globe"
      title={gettext("Add a host the box may reach")}
      sub={window_sub(@user)}
      request_close={Windows.ask_close("coding-host-window")}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <Components.action_button phx-click={Windows.ask_close("coding-host-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="coding-host-save"
        >
          {gettext("Add the host")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
