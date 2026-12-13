# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonSearch do
  @moduledoc """
  A mishka_gervaz form's relation loader whose people pickers search by name or address: a
  `:relation` field of `MishkaCmsCore.Accounts.User` in `:search` or `:search_multi` mode is
  searched with `MishkaAutomationWeb.Pickers.search_people/2` instead of its one `search_field`,
  then scoped by its own `load` as before, a page at a time. Every other field searches as
  gervaz does.

      mishka_gervaz do
        form do
          data_loader do
            relation MishkaAutomationWeb.PersonSearch
          end
        end
      end
  """

  use MishkaGervaz.Form.Web.DataLoader.RelationLoader

  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Accounts.User
  alias MishkaGervaz.Form.Web.DataLoader.RelationLoader

  @doc "The options of a people picker whose search box holds `text`, page `opts[:page]`."
  @spec search_options(map(), map(), String.t(), keyword()) ::
          {:ok, list({String.t(), String.t()}), boolean()} | {:error, term()}
  def search_options(field, state, text, opts \\ [])

  def search_options(%{resource: User} = field, state, text, opts)
      when is_binary(text) and text != "" do
    scope = Map.get(field, :load)

    searched =
      Map.put(field, :load, fn query, state ->
        query |> Pickers.search_people(text) |> scoped(scope, state)
      end)

    RelationLoader.load_paginated_options(
      searched,
      state,
      User,
      RelationLoader.resolve_display_field(field, User),
      Keyword.get(opts, :page, 1),
      nil
    )
  end

  def search_options(field, state, text, opts), do: super(field, state, text, opts)

  defp scoped(query, scope, state) when is_function(scope, 2), do: scope.(query, state)
  defp scoped(query, _scope, _state), do: query
end
