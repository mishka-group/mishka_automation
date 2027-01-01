# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.PicksHandler do
  @moduledoc """
  The picks of the Prompt chip's lists (`MishkaAutomation.AI.Builder.PromptSetup`: the models a
  comparison asks, who approves an agent's tools), handled as mishka_gervaz does, with one
  difference: a fourth model is not picked. A list opened with three models offers none, so one
  taken off there reads the list again.
  """
  use MishkaGervaz.Form.Web.Events.RelationHandler

  alias MishkaAutomation.AI.Builder.PromptSetup
  alias MishkaGervaz.Form.Web.Events.RelationHandler

  @impl true
  def handle("toggle", params, state, socket) do
    picked = RelationHandler.get_current_selected_list(state, :candidates)

    case params["filter"] == "candidates" and length(picked) >= PromptSetup.most_candidates() do
      true -> take_off(to_string(params["id"]) in picked, picked, params, state, socket)
      false -> super("toggle", params, state, socket)
    end
  end

  def handle(action, params, state, socket), do: super(action, params, state, socket)

  defp take_off(false, _picked, _params, _state, socket), do: {:noreply, socket}

  defp take_off(true, picked, params, state, socket) do
    {:noreply, new_socket} = RelationHandler.do_handle("toggle", params, state, socket)

    case RelationHandler.get_current_opts(state, :candidates) do
      %{dropdown_open?: true, options: options} when length(options) <= length(picked) ->
        every_option = %{"filter" => "candidates", "value" => ""}
        new_state = new_socket.assigns.form_state
        RelationHandler.do_handle("search", every_option, new_state, new_socket)

      _shut_or_all_listed ->
        {:noreply, new_socket}
    end
  end
end
