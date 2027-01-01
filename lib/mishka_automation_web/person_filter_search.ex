# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonFilterSearch do
  @moduledoc """
  `MishkaAutomationWeb.PersonSearch` for a mishka_gervaz table: a `:relation` filter of
  `MishkaCmsCore.Accounts.User` is searched by name or address
  (`MishkaAutomationWeb.Pickers.search_people/2`), then scoped by its own `load`, and each person is
  told from another of their name (`MishkaAutomationWeb.Pickers.telling_apart/1`). Every other filter
  searches as gervaz does.

      mishka_gervaz do
        table do
          data_loader do
            relation MishkaAutomationWeb.PersonFilterSearch
          end
        end
      end
  """

  use MishkaGervaz.Table.Web.DataLoader.RelationLoader

  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Accounts.User
  alias MishkaGervaz.Table.Web.DataLoader.RelationLoader

  @doc "A filter's options, a people filter's told apart by name."
  @spec load_options(map(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def load_options(%{resource: User} = filter, state, opts),
    do: super(Pickers.telling_apart(filter), state, opts)

  def load_options(filter, state, opts), do: super(filter, state, opts)

  @doc "The next page of a filter's options, as `load_options/3`."
  @spec load_more_options(map(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def load_more_options(%{resource: User} = filter, state, opts),
    do: super(Pickers.telling_apart(filter), state, opts)

  def load_more_options(filter, state, opts), do: super(filter, state, opts)

  @doc "What a filter has picked, a person told apart by name as among the options."
  @spec resolve_selected(map(), map(), list()) :: {:ok, list()} | {:error, term()}
  def resolve_selected(%{resource: User} = filter, state, ids),
    do: super(Pickers.telling_apart(filter), state, ids)

  def resolve_selected(filter, state, ids), do: super(filter, state, ids)

  @doc "The options of a people filter whose search box holds `text`, page `opts[:page]`."
  @spec search_options(map(), map(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def search_options(filter, state, text, opts \\ [])

  def search_options(%{resource: User} = filter, state, text, opts)
      when is_binary(text) and text != "" do
    told = Pickers.telling_apart(filter)

    searched =
      Map.put(filter, :load, fn query, state ->
        query |> Pickers.search_people(text) |> told.load.(state)
      end)

    RelationLoader.load_paginated_options(
      searched,
      state,
      User,
      RelationLoader.resolve_display_field(filter, User),
      Keyword.get(opts, :page, 1),
      nil
    )
  end

  def search_options(filter, state, text, opts), do: super(filter, state, text, opts)
end
