# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PageRead do
  @moduledoc """
  The first read of a page that reads after it connects, not in `mount/3`: the Library, the Plugin
  page, the Settings page's counts and Projects.

    * `start/3` keeps a part `AsyncResult.loading/0` (its skeleton, also on the first, static
      render) and reads it once the page is connected (`MishkaGervaz.Messages.start_async/3`);
    * the page's `handle_async/3` puts what was read and calls `ok/2`, or `failed/4` when the read
      ended in an error: the reason goes to the log and to telemetry, never to the person, who
      reads a sentence with **Try again** (`MishkaAutomationWeb.Components.read_state/1`, the
      page's `"read_retry"` with the part's name as `key`), which reads that part again.

  It is not `MishkaCmsCoreWeb.Live.Admin.Panel`: a panel keeps its value inside its async result,
  while these pages keep what they read as their own assigns, which a change they follow rewrites
  in place. Its event is not the panel's `"panel_retry"` either, which a page with a panel answers
  for its own blocks only.

  A later change the page follows reads again in place (`MishkaCmsCoreWeb.Live.Admin.LivePage`),
  with no skeleton.

  ## Telemetry

    * `[:mishka_cms, :automation_page, :read_failed]` when a part could not be read, with the
      metadata `:page` (the LiveView), `:part` and `:site_id`.
  """

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias Phoenix.LiveView.AsyncResult

  @failed [:mishka_cms, :automation_page, :read_failed]

  @doc "The telemetry event of a part that could not be read, see the moduledoc."
  @spec failed_event() :: [atom()]
  def failed_event, do: @failed

  @doc "Keeps `part` loading and, on a connected page, reads it with `fun`."
  @spec start(Phoenix.LiveView.Socket.t(), atom(), (-> term())) :: Phoenix.LiveView.Socket.t()
  def start(socket, part, fun) when is_atom(part) and is_function(fun, 0) do
    loading = Phoenix.Component.assign(socket, part, AsyncResult.loading())

    case Phoenix.LiveView.connected?(socket) do
      true -> MishkaGervaz.Messages.start_async(loading, part, fun)
      false -> loading
    end
  end

  @doc "Marks `part` read."
  @spec ok(Phoenix.LiveView.Socket.t(), atom()) :: Phoenix.LiveView.Socket.t()
  def ok(socket, part), do: Phoenix.Component.assign(socket, part, AsyncResult.ok(true))

  @doc "Marks `part` failed with `reason`, which goes to the log and to telemetry."
  @spec failed(Phoenix.LiveView.Socket.t(), atom(), module(), term()) ::
          Phoenix.LiveView.Socket.t()
  def failed(socket, part, page, reason) do
    site_id = socket.assigns.current_user.site_id

    Logger.warning("#{inspect(page)} could not read its #{part}: #{Raised.kinds(reason)}")

    :telemetry.execute(@failed, %{count: 1}, %{page: page, part: part, site_id: site_id})

    current = Map.get(socket.assigns, part) || AsyncResult.loading()
    Phoenix.Component.assign(socket, part, AsyncResult.failed(current, reason))
  end
end
