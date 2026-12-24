# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.Pairing do
  @moduledoc """
  Pairing a machine from a page (#40, #71): the window "Pair a machine", the drawer that shows the
  new code once with the command to run, and what both pages do with them.

  A page keeps `pairing` (the defaults of an open window, or nil) and `new_code` (what the drawer
  shows, or nil; `shown/2`). The code is in the socket only while the drawer is open: closing it
  drops the code, and nothing can read it again, so "Show the command" makes a new one.

  ## Test ids

  `coding-pair-window`, `coding-pair-save`, `coding-code-drawer`, `coding-code`, `coding-command`,
  `coding-key-command`, `coding-tell`,
  `coding-code-copy`, `coding-code-open`, `coding-code-close`, `coding-key-note`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines.PairForm
  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Hub
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Pickers, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @window "coding-pair-window"
  @drawer "coding-code-drawer"
  # The address of the hub with the tools of a coding agent.
  @group "dev"

  @doc "What a page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, pairing: nil, new_code: nil)

  @doc "Opens the window for a machine of `kind`, whose owner is the person on the page."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(%{assigns: %{current_user: user}} = socket, kind) do
    socket
    |> assign(:pairing, user |> defaults(kind) |> Map.put(:kind, kind))
    |> Windows.open(@window)
  end

  defp defaults(user, "server"),
    do: Map.merge(%{name: gettext("Server runner"), at_once: 6}, place(user))

  defp defaults(user, _kind), do: user |> place() |> Map.put(:owner_id, user.id)

  # A master on All sites picks the site first, so nothing of one is offered.
  defp place(%{site_id: nil}), do: %{}

  defp place(%{site_id: site_id} = user) do
    case Pickers.default_project(user, site_id) do
      nil -> %{project_ids: []}
      project -> %{project_ids: [project.id]}
    end
    |> Map.merge(%{site_id: site_id, wait_hours: Coding.settings(site_id).wait})
  end

  @doc "The machine was made: the window closes and the drawer shows its code."
  @spec made(Phoenix.LiveView.Socket.t(), CodingMachine.t()) :: Phoenix.LiveView.Socket.t()
  def made(socket, machine) do
    socket
    |> cancelled()
    |> show(machine)
    |> Toast.push(
      :ok,
      gettext("\"{$name}\" is waiting for its first call.", name: machine.name)
    )
  end

  @doc "The window was closed."
  @spec cancelled(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancelled(socket), do: socket |> Windows.close(@window) |> assign(:pairing, nil)

  @doc "Opens the drawer over the new code of `machine`, in its metadata."
  @spec show(Phoenix.LiveView.Socket.t(), CodingMachine.t()) :: Phoenix.LiveView.Socket.t()
  def show(socket, machine) do
    socket
    |> assign(:new_code, shown(machine, machine.__metadata__.code))
    |> Windows.open(@drawer, :drawer)
  end

  @doc "Closes the drawer and forgets the code."
  @spec done(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def done(socket), do: socket |> Windows.close(@drawer) |> assign(:new_code, nil)

  @doc """
  What the drawer shows of `machine` and its clear `code`: the `command` to run, `where` it goes,
  `key?`, whether the person makes a key for it first (`connect/1`), and `tell`, the words its agent
  is told after that, nil for a runner. The words stand apart, since a command may be a whole file.
  """
  @spec shown(CodingMachine.t(), String.t()) :: map()
  def shown(machine, code) do
    origin = machine.site_id |> Facts.origin() |> String.trim_trailing("/")

    Map.merge(
      %{id: machine.id, name: to_string(machine.name), kind: machine.kind, code: code},
      command(machine, origin, code)
    )
  end

  @doc """
  What adds the hub of `site_id` to the first agent a person starts: its `command`, `where` that goes
  and `key?`, whether it takes a key from `MISHKA_MCP_KEY`; nil with no site or no such agent.

  An agent signs in with the browser only where agents may register themselves, which a site has
  off until somebody turns it on (`MishkaAutomation.Hub.Settings.registration?/1`).
  """
  @spec connect(String.t() | nil) :: map() | nil
  def connect(nil), do: nil

  def connect(site_id) do
    address = site_id |> Facts.origin() |> Facts.address(@group)

    :coding_agents
    |> Plugins.all()
    |> Enum.filter(&(:pull in &1.info().ways))
    |> Enum.find_value(&connect(&1, address, site_id))
  end

  defp command(%{kind: :mcp, site_id: site_id} = machine, origin, code) do
    with {:ok, module} <- Plugins.fetch(:coding_agents, machine.agent),
         %{} = line <- connect(module, Facts.address(origin, @group), site_id) do
      Map.put(line, :tell, tell(code))
    else
      _gone -> %{command: nil, where: nil, key?: false, tell: tell(code)}
    end
  end

  defp command(_runner, origin, code) do
    %{
      command: "mishka-runner pair --site #{origin} --code #{code}",
      where: gettext("Install the runner first, then:"),
      key?: false,
      tell: nil
    }
  end

  defp tell(code), do: gettext("Pair this machine with the code {$code}", code: code)

  defp connect(module, address, site_id) do
    registration? = Hub.Settings.registration?(site_id)

    setup = %{
      address: address,
      name: "mishka",
      way: if(registration?, do: :browser, else: :key),
      token: nil,
      registration?: registration?
    }

    with %{text: text} = line <- setup |> module.connect() |> Enum.find(&(!&1[:note])),
         do: %{command: text, where: line[:sub] || line.title, key?: not registration?}
  end

  attr(:class, :any, default: nil)

  @doc "Where the key of a command is made, for a site whose agents don't sign in with the browser."
  def key_note(assigns) do
    assigns = assign(assigns, group: @group, variable: Hub.Connect.key_variable())

    ~H"""
    <p
      class={["m-0 text-[11.5px] font-bold leading-[1.55]", @class]}
      data-testid="coding-key-note"
    >
      {gettext(
        "It needs a key of its own that may change things: make it with Read only off, and set it on the machine as {$name} before this.",
        name: @variable
      )}
      <.link navigate={Routes.hub_mcp_path(@group)} class="text-inherit underline">
        {gettext("Make a key for it in the hub")}
      </.link>
    </p>
    """
  end

  attr(:pairing, :map, default: nil)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  @doc "The window \"Pair a machine\", while `pairing` holds its defaults."
  def window(assigns) do
    assigns = assign(assigns, form_id: "coding-pair-form-#{assigns.round}", resource: PairForm)

    ~H"""
    <UIAdapter.window
      :if={@pairing}
      id="coding-pair-window"
      icon="laptop"
      title={gettext("Pair a machine")}
      sub={
        gettext(
          "The machine calls this site, never the other way. It ends with a code that works once."
        )
      }
      request_close={Windows.ask_close("coding-pair-window")}
      class="sm:w-[min(760px,calc(100vw-48px))]"
      steady
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@pairing}
        notify_dirty
      />
      <:footer>
        <span class="min-w-0 flex-1 basis-[220px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "The code ends in 10 minutes. Nothing runs on the machine until its agent or runner has used it."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("coding-pair-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="coding-pair-save"
        >
          {gettext("Make the pairing code")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:new_code, :map, default: nil)
  attr(:here, :string, default: nil, doc: "the machine whose page this is: no way to open it")

  @doc "The drawer that shows a new code once, with the command to run and what happens next."
  def drawer(assigns) do
    ~H"""
    <UIAdapter.drawer
      id="coding-code-drawer"
      title={(@new_code && gettext("Pair \"{$name}\"", name: @new_code.name)) || ""}
      sub={gettext("Run this on the machine. The code works once and ends in 10 minutes.")}
      icon="laptop"
      request_close={JS.push("coding_code_done")}
      data-testid="coding-code-drawer"
    >
      <div :if={@new_code} class="flex flex-col gap-4">
        <div class="flex flex-wrap gap-1.5">
          <Components.chip testid="coding-code">
            {gettext("Code {$code}", code: @new_code.code)}
          </Components.chip>
          <Components.chip>{gettext("ends in 10 min")}</Components.chip>
        </div>
        <Components.drawer_section title={gettext("On the machine")}>
          <div :if={@new_code.key?} class="mb-3">
            <.key_note class="mb-2 text-[#6f6d68]" />
            <Components.drawer_code
              id="coding-key-command"
              title={gettext("First the key, in the same terminal")}
              code={"export #{Hub.Connect.key_variable()}='#{gettext("paste the key here")}'"}
            />
          </div>
          <Components.drawer_code
            :if={@new_code.command}
            id="coding-command"
            title={@new_code.where}
            code={@new_code.command}
          />
          <div :if={@new_code.tell} class="mt-3">
            <Components.drawer_code
              id="coding-tell"
              title={gettext("Then start the agent and tell it")}
              code={@new_code.tell}
            />
          </div>
          <p
            :if={@new_code.kind != :mcp}
            class="mt-2 mb-0 text-[11.5px] font-bold text-[#6f6d68]"
            data-testid="coding-runner-later"
          >
            {gettext("The runner's download is not released yet.")}
          </p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("What happens next")}>
          <Components.drawer_list items={next(@new_code)} />
        </Components.drawer_section>
        <Components.drawer_note>
          {gettext(
            "Until then it shows as \"Waiting for its first call\". If nobody uses the code in time, it shows as \"Not paired yet\" for a day, where you can make a new code. Then it is gone."
          )}
        </Components.drawer_note>
      </div>
      <:actions>
        <Components.action_button
          :if={@new_code && @new_code.command}
          phx-click={@new_code.command |> LivePage.copy() |> JS.push("coding_copied")}
          data-testid="coding-code-copy"
        >
          {gettext("Copy the command")}
        </Components.action_button>
        <Components.action_button
          :if={@new_code && @new_code.id != @here}
          variant={:primary}
          navigate={Routes.machine_path(@new_code.id)}
          data-testid="coding-code-open"
        >
          {gettext("Open the machine")}
        </Components.action_button>
        <Components.action_button
          :if={@new_code && @new_code.id == @here}
          variant={:primary}
          phx-click="coding_code_done"
          data-testid="coding-code-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end

  defp next(new_code),
    do: [
      %{
        title: gettext("The machine calls this site with the code"),
        note: gettext("Only outbound. Nothing has to be opened on its network."),
        tone: :info
      },
      key_text(new_code),
      %{
        title: gettext("It shows as \"Connected\""),
        note: gettext("Then it can take work."),
        tone: :ok
      }
    ]

  defp key_text(%{key?: true}),
    do: %{
      title: gettext("The machine is tied to its agent's key"),
      note:
        gettext(
          "The code is thrown away. Unpairing the machine ends that key, so use a key for this machine alone."
        ),
      tone: :info
    }

  defp key_text(%{kind: :mcp}),
    do: %{
      title: gettext("The machine is tied to its agent's own sign-in"),
      note: gettext("The code is thrown away. The sign-in can be ended here at any time."),
      tone: :info
    }

  defp key_text(_runner),
    do: %{
      title: gettext("It gets its own key, sealed"),
      note: gettext("The code is thrown away. The key can be revoked here at any time."),
      tone: :info
    }

  @doc "The presses of the window and the drawer; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("coding_pair", %{"kind" => kind}, socket) when kind in ~w(mcp runner server),
    do: when_may_write(socket, &open(&1, kind))

  def press("coding_pair", _params, socket), do: when_may_write(socket, &open(&1, "mcp"))
  def press("coding_code_done", _params, %{assigns: %{new_code: nil}} = socket), do: socket
  def press("coding_code_done", _params, socket), do: done(socket)

  def press("coding_copied", _params, socket),
    do: Toast.push(socket, :info, gettext("Copied."))

  def press(_event, _params, _socket), do: nil

  defp when_may_write(socket, open) do
    case may_write?(socket.assigns.current_user) do
      true -> open.(socket)
      false -> socket
    end
  end

  @doc "Whether `user` may make and change machines."
  @spec may_write?(map()) :: boolean()
  def may_write?(user) do
    MishkaCmsCore.Accounts.Checks.AccessPermissions.match?(user, %{},
      permissions: CodingMachine.writers()
    )
  end
end
