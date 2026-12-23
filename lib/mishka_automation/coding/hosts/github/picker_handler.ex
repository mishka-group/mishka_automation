# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PickerHandler do
  @moduledoc """
  Opens, searches and pages the Repository list of
  `MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup`. mishka_gervaz reads the options of a
  list in the page's own process, which is right for a query and wrong for GitHub: here the read
  runs beside it, the list says that it is reading, and only the newest search is drawn. Picking
  and clearing are gervaz's own.
  """
  use MishkaGervaz.Form.Web.Events.RelationHandler

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.{Repository, RepositoryPicker}
  alias MishkaGervaz.Form.Web.Events.RelationHandler
  alias MishkaGervaz.Form.Web.State
  alias MishkaGervaz.Messages

  @impl true
  def handle("focus", params, state, socket), do: read(params, state, socket, "", [])

  def handle("search", %{} = params, state, socket) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, _field} ->
        {:ok, text} = RelationHandler.get_search_term(params, name)
        read(params, state, socket, text, [])

      _unknown ->
        {:noreply, socket}
    end
  end

  def handle("load_more", params, state, socket) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, _field} ->
        list = RelationHandler.get_current_opts(state, name)
        read(params, state, socket, list[:search_term] || "", repositories(list[:options]))

      _unknown ->
        {:noreply, socket}
    end
  end

  def handle(action, params, state, socket), do: super(action, params, state, socket)

  # The next page follows from how many are listed: gervaz counts pages only for a read of its own.
  defp read(params, state, socket, text, listed) do
    case RelationHandler.get_field(params, state) do
      {:ok, name, field} ->
        page = div(length(listed), Repository.shown()) + 1
        new_state = reading(state, name, listed, %{page: page, search_term: text})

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
