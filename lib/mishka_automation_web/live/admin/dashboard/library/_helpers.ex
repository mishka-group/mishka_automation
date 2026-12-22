# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers do
  @moduledoc """
  Small pure functions the Library pages share.
  """

  alias MishkaAutomation.Hub.Rules
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @doc """
  How loose a tool's policy is, so two policies compare: `:alone` (runs by itself) is 0, `:ask`
  (asks a person first) is 1, `:never` is 2.

      iex> MishkaAutomationWeb.Live.Admin.Dashboard.Library.Helpers.rank(:ask)
      1
  """
  @spec rank(:alone | :ask | :never) :: 0 | 1 | 2
  def rank(:alone), do: 0
  def rank(:ask), do: 1
  def rank(:never), do: 2

  @doc "Whether a message may be of a change to the hub's rules (`MishkaAutomation.Hub.Rules`)."
  defguard is_rules_message(message)
           when (is_tuple(message) and elem(message, 0) == :hub_rules) or
                  (is_map(message) and is_map_key(message, :channel))

  @doc "A page's answer to such a message: `reread` soon when the rules did change."
  @spec rules_heard(Phoenix.LiveView.Socket.t(), term(), (Phoenix.LiveView.Socket.t() ->
                                                            Phoenix.LiveView.Socket.t())) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  def rules_heard(socket, message, reread) do
    case Rules.changed?(message) do
      true -> {:noreply, LivePage.soon(socket, reread)}
      false -> {:noreply, socket}
    end
  end
end
