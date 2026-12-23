# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.People.Helpers do
  @moduledoc """
  How People and one person read themselves again when they hear a change: off the LiveView's
  process (`Phoenix.LiveView.start_async/3`, as `:refresh`), at most once every two seconds, and
  never twice at once. A change heard while a read runs, or within two seconds of the last one,
  reads again once when the read ends or the two seconds are up (the page's `:people_refresh`
  message). A press of the person on the page (a save, an Undo) reads at once (`now: true`), still
  off the process.

      defp refresh(socket), do: Helpers.refresh(socket, &read/1)
      def handle_async(:refresh, {:ok, read}, socket), do: ... Helpers.refreshed(socket, &read/1)
      def handle_info(:people_refresh, socket), do: {:noreply, Helpers.due(socket, &read/1)}

  `read` is the page's function of its socket that answers the zero-arity function the task runs,
  so the task holds only what it reads with.
  """

  import Phoenix.Component, only: [assign: 3]

  alias MishkaAutomation.Topics

  @every 2_000
  @due :people_refresh

  @doc "What People and one person follow for `site_id`: all their rows and numbers are read from."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.runs(site_id) ++
        Topics.cards(site_id) ++
        Topics.projects(site_id) ++
        Topics.members(site_id) ++
        Topics.removals(site_id) ++
        Topics.people(site_id) ++ Topics.spend(site_id) ++ Topics.budgets(site_id)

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

  @doc """
  Whether rows read for `{key, shown}` (the words, project and kind, and how many rows were shown
  when the read started) still fit a page that now shows `{key, shown}`: `:same` when they do,
  `:other_words` when the person changed the words, project or kind since (the rows are dropped),
  `:fewer_rows` when Show more added rows since (the page reads again, so its rows never shrink).
  """
  @spec fits({term(), non_neg_integer()}, {term(), non_neg_integer()}) ::
          :same | :other_words | :fewer_rows
  def fits({key, _read}, {now_key, _shown}) when key != now_key, do: :other_words
  def fits({_key, read}, {_now_key, shown}) when read < shown, do: :fewer_rows
  def fits(_read_for, _now), do: :same

  defp again(socket, true, read), do: refresh(socket, read)
  defp again(socket, false, _read), do: socket

  defp wait(nil), do: 0
  defp wait(at), do: at + @every - now()

  defp start(socket, read) do
    socket
    |> assign(:refreshing?, true)
    |> assign(:refreshed_at, now())
    |> MishkaGervaz.Messages.start_async(:refresh, read.(socket))
  end

  defp now, do: System.monotonic_time(:millisecond)
end
