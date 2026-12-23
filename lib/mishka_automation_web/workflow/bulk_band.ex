# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.BulkBand do
  @moduledoc """
  The person's bulk works (`MishkaAutomation.BulkWork`, #143) at the top of the Workflows page: how
  far each one is with its Stop, then what it did, what it left as it was and why, its Undo, and
  after a Stop its Go on, which does the rest.

  A page attaches it once (`attach/1`): it assigns `:bulk_works`, reads them when the page connects
  (one query), follows them (`MishkaAutomation.Topics.bulk/1`), and answers the band's own events
  (`bulk_stop`, `bulk_go_on`, `bulk_undo`, `bulk_close`, `bulk_left` and `bulk_left_close`), so the page writes no
  handler. A reload, another tab and another day show the same work.

  ## Test ids

  `bulk-work` (with `data-state`), `bulk-progress`, `bulk-stop`, `bulk-go-on`, `bulk-undo`, `bulk-close`,
  `bulk-left`; the window's own in `MishkaAutomationWeb.Templates.BulkLeftRows`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1]

  alias MishkaAutomation.{Bulk, Topics}
  alias MishkaAutomation.Bulk.Words
  alias MishkaAutomation.Workflow.States
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.{JS, Socket}

  @window "bulk-left-window"

  @doc "Follows the person's works on this page and answers the band's events."
  @spec attach(Socket.t()) :: Socket.t()
  def attach(socket) do
    if connected?(socket),
      do:
        Phoenix.PubSub.subscribe(
          MishkaCmsCore.PubSub,
          Topics.bulk(socket.assigns.current_user.id)
        )

    socket
    |> assign(bulk_works: [], bulk_left: nil)
    |> attach_hook(:automation_bulk, :handle_info, &heard/2)
    |> attach_hook(:automation_bulk_events, :handle_event, &event/3)
    |> load()
  end

  @doc "Reads the works again, on a connected page."
  @spec load(Socket.t()) :: Socket.t()
  def load(socket) do
    case connected?(socket) do
      true -> assign(socket, :bulk_works, Bulk.open(socket.assigns.current_user))
      false -> socket
    end
  end

  defp heard({:bulk_moved, _work_id}, socket), do: {:halt, LivePage.soon(socket, &load/1)}
  defp heard(_message, socket), do: {:cont, socket}

  defp event("bulk_stop", params, socket), do: {:halt, press(socket, params, &Bulk.stop/2)}
  defp event("bulk_go_on", params, socket), do: {:halt, press(socket, params, &Bulk.go_on/2)}
  defp event("bulk_undo", params, socket), do: {:halt, press(socket, params, &Bulk.undo/2)}
  defp event("bulk_close", params, socket), do: {:halt, press(socket, params, &Bulk.close/2)}

  defp event("bulk_left", %{"id" => id}, socket) do
    case work(socket, id) do
      nil -> {:halt, load(socket)}
      work -> {:halt, socket |> assign(:bulk_left, work) |> Windows.open(@window)}
    end
  end

  # Escape reaches every window of the page, the hidden ones too: a closed one is left alone.
  defp event("bulk_left_close", _params, %{assigns: %{bulk_left: nil}} = socket),
    do: {:halt, socket}

  defp event("bulk_left_close", _params, socket),
    do: {:halt, socket |> Windows.close(@window) |> assign(:bulk_left, nil)}

  defp event(_event, _params, socket), do: {:cont, socket}

  # Pressed in two tabs, or as the work ended: the second press changes nothing and draws what is.
  defp press(socket, %{"id" => id}, act) do
    with %{} = work <- work(socket, id),
         {:error, error} <- act.(work, socket.assigns.current_user) do
      socket |> Toast.push(:info, States.message(error)) |> load()
    else
      _gone_or_done -> load(socket)
    end
  end

  defp work(socket, id), do: Enum.find(socket.assigns.bulk_works, &(&1.id == id))

  @doc "The band of each work the person has not closed."
  attr(:works, :list, required: true)

  def band(assigns) do
    ~H"""
    <Components.banner :for={work <- @works} tone={tone(work)} icon={icon(work)} testid="bulk-band">
      <div data-testid="bulk-work" data-state={work.state} data-kind={work.kind}>
        <.working :if={work.state == :working} work={work} />
        <.ended :if={work.state != :working} work={work} />
      </div>
      <:actions>
        <Components.action_button
          :if={work.state == :working}
          phx-click={JS.push("bulk_stop", value: %{id: work.id})}
          phx-disable-with={gettext("Stopping…")}
          data-testid="bulk-stop"
        >
          {gettext("Stop")}
        </Components.action_button>
        <Components.action_button
          :if={work.state != :working and Words.left_count(work) > 0}
          phx-click={JS.push("bulk_left", value: %{id: work.id})}
          data-testid="bulk-left"
        >
          {gettext("See which and why")}
        </Components.action_button>
        <Components.action_button
          :if={Bulk.go_on?(work)}
          phx-click={JS.push("bulk_go_on", value: %{id: work.id})}
          data-testid="bulk-go-on"
        >
          {gettext("Go on")}
        </Components.action_button>
        <Components.action_button
          :if={Bulk.undo?(work)}
          phx-click={JS.push("bulk_undo", value: %{id: work.id})}
          data-testid="bulk-undo"
        >
          {gettext("Undo")}
        </Components.action_button>
        <Components.action_button
          :if={work.state != :working}
          phx-click={JS.push("bulk_close", value: %{id: work.id})}
          data-testid="bulk-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  attr(:work, :any, required: true)

  defp working(assigns) do
    assigns = assign(assigns, :percent, percent(assigns.work))

    ~H"""
    <strong>{Words.doing(@work)}</strong>
    <span class="block font-medium">
      {Words.so_far(@work)} {gettext("You can leave this page, it goes on without you.")}
    </span>
    <span
      role="progressbar"
      aria-valuemin="0"
      aria-valuemax="100"
      aria-valuenow={@percent}
      aria-label={Words.doing(@work)}
      class="mt-2 block h-1.5 w-full overflow-hidden rounded bg-white"
      data-testid="bulk-progress"
    >
      <span
        class="block h-full rounded bg-[#5b57d6] transition-[width] duration-300"
        style={"width: #{@percent}%"}
      ></span>
    </span>
    """
  end

  attr(:work, :any, required: true)

  defp ended(assigns) do
    ~H"""
    <strong>
      <span :if={@work.state == :stopped}>{gettext("Stopped.")}</span>
      {Words.done(@work)}
    </strong>
    <span :if={Words.left_count(@work) > 0} class="block font-medium">{Words.left(@work)}</span>
    """
  end

  defp percent(%{total: total, done: done, left: left}),
    do: div((done + left) * 100, max(total, 1))

  defp tone(%{state: :working}), do: :info
  defp tone(work), do: if(whole?(work), do: :ok, else: :warn)

  defp icon(%{state: :working}), do: "clock"
  defp icon(work), do: if(whole?(work), do: "check", else: "warn")

  defp whole?(work), do: work.state == :done and Words.left_count(work) == 0

  @doc "The window that lists the workflows a work left as they were."
  attr(:work, :any, required: true)
  attr(:current_user, :any, required: true)

  def left_window(assigns) do
    assigns = assign(assigns, :window, @window)

    ~H"""
    <UIAdapter.window
      id={@window}
      icon="flow"
      title={left_title(@work)}
      sub={@work && Words.left(@work)}
      request_close={JS.push("bulk_left_close")}
      class="sm:w-[min(760px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@work}
        module={MishkaGervaz.Table.Web.Live}
        id={"bulk-left-#{@work.id}"}
        resource={MishkaAutomation.BulkRow}
        current_user={@current_user}
        fixed_filters={%{work: @work.id}}
      />
    </UIAdapter.window>
    """
  end

  defp left_title(%{stays_paused: count}) when is_integer(count) and count > 0,
    do: gettext("Not as they were before")

  defp left_title(_work), do: gettext("Left as they were")
end
