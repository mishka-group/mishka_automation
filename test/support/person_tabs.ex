# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.PersonTab do
  @moduledoc """
  A tab another extension adds to One person, as a LiveComponent that holds its own window: it
  draws the messages the page handed it (`heard:`), tells the test of each, and asks the page to open its window
  (`{:person_window, :open, id}`). Two of them, `MishkaAutomation.Test.Hooks.PersonTabs`'
  `"test_a.tab"` and `"test_b.tab"`, prove the page hands each the messages while it shows.
  """
  use Phoenix.LiveComponent

  @impl true
  def update(%{heard: message}, socket) do
    with pid when is_pid(pid) <- :persistent_term.get({__MODULE__, :test}, nil),
         do: send(pid, {:person_tab_heard, socket.assigns.part.key, message})

    {:ok, assign(socket, :heard, [inspect(message) | socket.assigns.heard])}
  end

  def update(assigns, socket),
    do: {:ok, socket |> assign(assigns) |> assign_new(:heard, fn -> [] end)}

  @impl true
  def handle_event("open", _params, socket) do
    send(self(), {:person_window, :open, window(socket.assigns.part.key)})
    {:noreply, socket}
  end

  @doc "The id of the window the tab `key` draws."
  @spec window(String.t()) :: String.t()
  def window(key), do: String.replace(key, ".", "-") <> "-window"

  @impl true
  def render(assigns) do
    ~H"""
    <div data-testid={"person-test-tab-" <> @part.key}>
      <p :for={line <- @heard} data-testid="person-test-heard">{line}</p>
      <button type="button" phx-click="open" phx-target={@myself} data-testid="person-test-open">
        Open
      </button>
    </div>
    """
  end
end

defmodule MishkaAutomation.Test.Hooks.PersonTabs do
  @moduledoc "Two LiveComponent tabs on One person (`MishkaAutomation.Test.PersonTab`)."
  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 90}

  @impl true
  def call(%{page: "automation.person", kind: :tab, parts: parts} = data) do
    mine =
      for {key, order} <- [{"test_a.tab", 80}, {"test_b.tab", 81}],
          do: %{key: key, label: key, order: order, component: MishkaAutomation.Test.PersonTab}

    {:reply, %{data | parts: parts ++ mine}}
  end

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Test.Hooks.HubPersonActions do
  @moduledoc """
  A `"hub:person_actions"` plugin: it hides New MCP for them, adds a link and a button of its
  own to "MCPs they may use", and tells the test when its button runs and on whom.
  """
  use MishkaInstaller.Event.Hook, event: "hub:person_actions", initial: %{priority: 50}

  @impl true
  def call(%{actions: actions} = data) do
    kept = Enum.reject(actions, &(&1.key == "new_mcp"))

    mine = [
      %{key: "audit", label: "Audit their keys", icon: "shield", run: {__MODULE__, :audit}},
      %{
        key: "guide",
        label: "Read the guide",
        icon: "book",
        navigate: "/admin/dashboard/automation/hub"
      }
    ]

    {:reply, %{data | actions: kept ++ mine}}
  end

  @doc "The button it adds: tells the test, and leaves the page as it is."
  @spec audit(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def audit(socket, person) do
    with pid when is_pid(pid) <- :persistent_term.get({__MODULE__, :test}, nil),
         do: send(pid, {:person_action, "audit", person.id})

    socket
  end
end
