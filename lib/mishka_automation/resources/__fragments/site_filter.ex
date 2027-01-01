# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.SiteFilter do
  @moduledoc """
  The Site filter of a table whose rows are of several sites, for a master on All sites: a search over the
  sites' names, fifteen a page, that keeps the rows of the picked one, in the database.

      fragments: [MishkaAutomation.Resources.Fragments.SiteFilter, ...]

  The table's template draws it with `MishkaAutomationWeb.PageFilters.site/1`, which leaves it out on one
  site. It is a master's (`restricted true`), so what the address or an event of a site's own people says for it
  is not read: their rows are their site's whatever it is.

  A table whose rows are no table of the database (`Ash.DataLayer.Simple`), and that reads a page of them
  itself, gives its read an argument `:site`, and gets the pick there.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  mishka_gervaz do
    table do
      filters do
        filter :site, :relation do
          restricted true
          resource MishkaCmsCore.Runtime.Site
          mode :search
          display_field :name
          search_field :name
          min_chars 1
          page_size 15
          load &MishkaAutomationWeb.Pickers.sites/2
          apply &__MODULE__.keep/3

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder &MishkaAutomationWeb.Control.Page.all_sites/0
            extra %{clearable: true}
          end
        end
      end
    end
  end

  @doc """
  Keeps `query` to the rows of the site `site_id`: its read's `:site` argument when it has one, else a filter.
  For a reader of one site, whose rows are all of it, it changes nothing.
  """
  @spec keep(Ash.Query.t(), String.t(), map()) :: Ash.Query.t()
  def keep(query, _site_id, %{current_user: %{site_id: "" <> _own}}), do: query

  def keep(%{resource: resource} = query, site_id, _context) do
    read = Ash.Resource.Info.primary_action(resource, :read)

    case read && Enum.any?(read.arguments, &(&1.name == :site)) do
      true -> Ash.Query.set_argument(query, :site, site_id)
      _no_argument -> Ash.Query.filter(query, site_id == ^site_id)
    end
  end
end
