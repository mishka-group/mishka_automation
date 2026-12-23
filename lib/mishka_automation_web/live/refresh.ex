# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Refresh do
  @moduledoc """
  How a page that hears many changes (People, one person, Evals) reads itself again: off the
  LiveView's process (`Phoenix.LiveView.start_async/3`, as `:refresh`), at most once every two
  seconds, and never twice at once. A change heard while a read runs, or within two seconds of the
  last one, reads again once when the read ends or the two seconds are up (the page's
  `:refresh_due` message). A press of the person on the page (a save, an Undo) reads at once
  (`now: true`), still off the process.

      defp refresh(socket), do: Refresh.refresh(socket, &read/1)
      def handle_async(:refresh, {:ok, read}, socket), do: ... Refresh.refreshed(socket, &read/1)
      def handle_info(:refresh_due, socket), do: {:noreply, Refresh.due(socket, &read/1)}

  `read` is the page's function of its socket that answers the zero-arity function the task runs,
  so the task holds only what it reads with. The page gathers what its changes move in `:heard`;
  a read that starts takes it along and leaves `:none_heard`, which the page assigns as it mounts.
  """

  import Phoenix.Component, only: [assign: 3]

  @every 2_000
  @due :refresh_due

  @doc "The fewest milliseconds between two reads."
  @spec every() :: pos_integer()
  def every, do: @every

  @doc "The message a page gets when a read held back is due."
  @spec due_message() :: atom()
  def due_message, do: @due

  @doc """
  Reads the page again with `read` (see the moduledoc): at once off the process, later when a read
  runs or ran within `every/0`, or at once with `now: true` unless a read runs.
  """
  @spec refresh(
          Phoenix.LiveView.Socket.t(),
          (Phoenix.LiveView.Socket.t() -> (-> term())),
          keyword()
        ) ::
          Phoenix.LiveView.Socket.t()
  def refresh(socket, read, opts \\ []) do
    assigns = socket.assigns
    wait = wait(Map.get(assigns, :refreshed_at))

    cond do
      Map.get(assigns, :refreshing?) == true -> assign(socket, :refresh_again?, true)
      Keyword.get(opts, :now, false) or wait <= 0 -> start(socket, read)
      is_reference(Map.get(assigns, :refresh_due)) -> socket
      true -> assign(socket, :refresh_due, Process.send_after(self(), @due, wait))
    end
  end

  @doc "The read held back is due: it runs now, or after the read that runs."
  @spec due(Phoenix.LiveView.Socket.t(), (Phoenix.LiveView.Socket.t() -> (-> term()))) ::
          Phoenix.LiveView.Socket.t()
  def due(socket, read) do
    socket
    |> assign(:refresh_due, nil)
    |> refresh(read)
  end

  @doc "A read ended: a change heard while it ran reads once more, within `every/0`."
  @spec refreshed(Phoenix.LiveView.Socket.t(), (Phoenix.LiveView.Socket.t() -> (-> term()))) ::
          Phoenix.LiveView.Socket.t()
  def refreshed(socket, read) do
    again? = Map.get(socket.assigns, :refresh_again?) == true

    socket
    |> assign(:refreshing?, false)
    |> assign(:refresh_again?, false)
    |> again(again?, read)
  end

  defp again(socket, true, read), do: refresh(socket, read)
  defp again(socket, false, _read), do: socket

  defp wait(nil), do: 0
  defp wait(at), do: at + @every - now()

  defp start(socket, read) do
    task = read.(socket)

    socket
    |> assign(:refreshing?, true)
    |> assign(:refreshed_at, now())
    |> assign(:heard, Map.get(socket.assigns, :none_heard))
    |> MishkaGervaz.Messages.start_async(:refresh, task)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
