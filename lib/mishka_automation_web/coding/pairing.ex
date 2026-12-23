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
  `coding-code-copy`, `coding-code-open`, `coding-code-close`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines.PairForm
  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Pickers, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @window "coding-pair-window"
  @drawer "coding-code-drawer"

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

  @doc "What the drawer shows of `machine` and its clear `code`."
  @spec shown(CodingMachine.t(), String.t()) :: map()
  def shown(machine, code) do
    origin = Facts.origin(machine.site_id)

    %{
      id: machine.id,
      name: to_string(machine.name),
      kind: machine.kind,
      code: code,
      command: command(machine, String.trim_trailing(origin, "/"), code)
    }
  end

  @doc "The command that adds the hub of `site_id` to the first agent a person starts; nil with no site or no such agent."
  @spec connect(String.t() | nil) :: String.t() | nil
  def connect(nil), do: nil

  def connect(site_id) do
    address = site_id |> Facts.origin() |> Facts.address("dev")

    :coding_agents
    |> Plugins.all()
    |> Enum.filter(&(:pull in &1.info().ways))
    |> Enum.find_value(&List.first(connect(&1, address)))
  end

  defp command(%{kind: :mcp} = machine, origin, code) do
    lines =
      case Plugins.fetch(:coding_agents, machine.agent) do
        {:ok, module} -> connect(module, Facts.address(origin, "dev"))
        _gone -> []
      end

    Enum.join(
      lines ++ ["# " <> gettext("then tell the agent: pair with code {$code}", code: code)],
      "\n"
    )
  end

  defp command(_runner, origin, code), do: "mishka-runner pair --site #{origin} --code #{code}"

  defp connect(module, address) do
    %{address: address, name: "mishka", way: :browser, registration?: true}
    |> module.connect()
    |> Enum.reject(& &1[:note])
    |> Enum.map(& &1.text)
    |> Enum.take(1)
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
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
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
          <Components.drawer_code
            id="coding-command"
            title={command_title(@new_code.kind)}
            code={@new_code.command}
          />
          <p
            :if={@new_code.kind != :mcp}
            class="mt-2 mb-0 text-[11.5px] font-bold text-[#6f6d68]"
            data-testid="coding-runner-later"
          >
            {gettext("The runner's download is not released yet.")}
          </p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("What happens next")}>
          <Components.drawer_list items={next(@new_code.kind)} />
        </Components.drawer_section>
        <Components.drawer_note>
          {gettext(
            "Until then it shows as \"Waiting for its first call\". A code that was not used in time makes no machine."
          )}
        </Components.drawer_note>
      </div>
      <:actions>
        <Components.action_button
          :if={@new_code}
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

  defp command_title(:mcp), do: gettext("In a terminal:")
  defp command_title(_runner), do: gettext("Install the runner first, then:")

  defp next(kind),
    do: [
      %{
        title: gettext("The machine calls this site with the code"),
        note: gettext("Only outbound. Nothing has to be opened on its network."),
        tone: :info
      },
      key_text(kind),
      %{
        title: gettext("It shows as \"Connected\""),
        note: gettext("Then it can take work."),
        tone: :ok
      }
    ]

  defp key_text(:mcp),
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
