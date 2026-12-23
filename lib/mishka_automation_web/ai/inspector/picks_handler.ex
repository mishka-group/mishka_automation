# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.PicksHandler do
  @moduledoc """
  The picks of the Prompt chip's lists (`MishkaAutomation.AI.Builder.PromptSetup`: the models a
  comparison asks, who approves an agent's tools), handled as mishka_gervaz does, with four
  differences:

    * a fourth model is not picked, and none is offered when the list is opened with three;
    * a pick that does not fit (one model alone) is said under its field at once,
      as a typed value is, although the form was never saved;
    * a chip taken off leaves the list as it was, open or shut;
    * the open list keeps its order while records are picked, so a second press hits what it aims at.
  """
  use MishkaGervaz.Form.Web.Events.RelationHandler

  import Phoenix.Component, only: [assign: 3]

  alias MishkaAutomation.AI.Builder.PromptSetup
  alias MishkaGervaz.Form.Web.Events
  alias MishkaGervaz.Form.Web.Events.RelationHandler
  alias MishkaGervaz.Form.Web.State

  @impl true
  def handle("toggle", params, state, socket) do
    with {:ok, name, field} <- RelationHandler.get_field(params, state),
         false <- full?(name, params, state) do
      before = RelationHandler.get_current_opts(state, name)
      {:noreply, new_socket} = super("toggle", params, state, socket)
      new_state = new_socket.assigns.form_state |> listed(name, field, before) |> said()
      {:noreply, assign(new_socket, :form_state, new_state)}
    else
      _unknown_or_full -> {:noreply, socket}
    end
  end

  def handle("clear", params, state, socket) do
    {:noreply, new_socket} = super("clear", params, state, socket)
    {:noreply, assign(new_socket, :form_state, said(new_socket.assigns.form_state))}
  end

  def handle(action, params, state, socket), do: super(action, params, state, socket)

  defp full?(name, params, state) do
    picked = RelationHandler.get_current_selected_list(state, name)
    most?(state, name) and to_string(params["id"]) not in picked
  end

  # The list after a pick: shut when it was shut, else what may still be picked under the words it
  # was searched with, in the places it had. The last pick allowed changes no row.
  defp listed(state, name, field, before) do
    cond do
      before[:dropdown_open?] != true -> put_list(state, name, %{dropdown_open?: false})
      most?(state, name) -> put_list(state, name, Map.take(before, [:options, :has_more?, :page]))
      true -> put_list(state, name, offered(state, field, before))
    end
  end

  defp most?(state, :candidates) do
    picked = RelationHandler.get_current_selected_list(state, :candidates)
    length(picked) >= PromptSetup.most_candidates()
  end

  defp most?(_state, _name), do: false

  defp offered(state, field, before) do
    search_term = before[:search_term]
    loader = RelationHandler.relation_loader(state)

    read =
      case search_term do
        text when is_binary(text) and text != "" -> loader.search_options(field, state, text)
        _none -> loader.load_options(field, state)
      end

    case read do
      {:ok, options, more?} ->
        %{
          options: in_place(options, before[:options] || []),
          has_more?: more?,
          page: 1,
          search_term: search_term
        }

      {:error, _unread} ->
        %{}
    end
  end

  # The options that were listed in the order they had, and those new to the list after them.
  defp in_place(options, listed) do
    places = listed |> Enum.with_index() |> Map.new(fn {{_label, value}, at} -> {value, at} end)
    Enum.sort_by(options, fn {_label, value} -> Map.get(places, value, map_size(places)) end)
  end

  defp put_list(state, name, changes) do
    list = state |> RelationHandler.get_current_opts(name) |> Map.merge(changes)
    State.update(state, relation_options: Map.put(state.relation_options, name, list))
  end

  # The errors of the fields that say theirs while the form is filled in and hold something.
  defp said(%{form: %{source: source} = form} = state) do
    params = AshPhoenix.Form.params(source)

    names =
      for %{live_errors: true, name: name} <- state.static.fields,
          params[to_string(name)] not in [nil, "", []],
          do: name

    errors = state |> Events.validation_handler() |> then(& &1.build_errors(form))
    State.update(state, errors: Map.take(errors, names))
  end

  defp said(state), do: state
end
