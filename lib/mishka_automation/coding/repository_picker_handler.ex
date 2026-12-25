# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.RepositoryPickerHandler do
  @moduledoc """
  Opens, searches and pages the Repository list of a Setup form
  (`MishkaAutomation.Coding.RepositoryPicker`). mishka_gervaz reads the options of a
  list in the page's own process, which is right for a query and wrong for a code host: here the read
  runs beside it, the list says that it is reading, and only the newest search is drawn. Picking
  and clearing are gervaz's own.
  """
  use MishkaGervaz.Form.Web.Events.RelationHandler

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3]

  alias MishkaAutomation.Coding.RepositoryPicker
  alias MishkaGervaz.Form.Web.Events.RelationHandler
  alias MishkaGervaz.Form.Web.State
  alias MishkaGervaz.Messages

  @impl true
  def handle(action, params, state, socket) when action in ["focus", "search", "load_more"] do
    case RelationHandler.get_field(params, state) do
      {:ok, _name, %{resource: resource}} when not is_nil(resource) ->
        super(action, params, state, socket)

      _of_a_code_host ->
        asked(action, params, state, socket)
    end
  end

  def handle(action, params, state, socket), do: super(action, params, state, socket)

  defp asked("focus", params, state, socket), do: read(params, state, socket, "", [], 1)

  defp asked("search", params, state, socket) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, _field} ->
        {:ok, text} = RelationHandler.get_search_term(params, name)
        read(params, state, socket, text, [], 1)

      _unknown ->
        {:noreply, socket}
    end
  end

  defp asked("load_more", params, state, socket) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, _field} ->
        list = RelationHandler.get_current_opts(state, name)
        listed = repositories(list[:options])
        read(params, state, socket, list[:search_term] || "", listed, (list[:read_page] || 1) + 1)

      _unknown ->
        {:noreply, socket}
    end
  end

  # `:read_page` is the last page that was asked for: gervaz's own `:page` is 1 again after each read.
  defp read(params, state, socket, text, listed, page) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, field} ->
        new_state = reading(state, name, listed, %{read_page: page, search_term: text})

        new_socket =
          socket
          |> assign(:form_state, new_state)
          |> Messages.start_read({:load_relation, name}, fn ->
            {:ok, options, more?} =
              RepositoryPicker.search_options(field, state, text, page: page)

            {:ok, listed ++ options, more?}
          end)

        {:noreply, new_socket}

      _unknown ->
        {:noreply, socket}
    end
  end

  defp reading(state, name, listed, asked) do
    list =
      state
      |> RelationHandler.get_current_opts(name)
      |> Map.merge(%{
        options: listed ++ [RepositoryPicker.line(gettext("Reading the repositories…"))],
        has_more?: false,
        loading?: true,
        dropdown_open?: true
      })
      |> Map.merge(asked)

    State.update(state, relation_options: Map.put(state.relation_options, name, list))
  end

  defp repositories(options), do: Enum.reject(options || [], &match?({_line, ""}, &1))
end
