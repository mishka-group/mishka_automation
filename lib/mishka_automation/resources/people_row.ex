# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PeopleRow do
  @moduledoc """
  The rows of the People table (#32, #221): one a person who takes part in Automation on the
  reader's site (on every site, for a master on All sites), ten at a time, with what they made,
  the runs they started, their spend, and the cards they answered and that wait for them
  (`person`, `MishkaAutomationWeb.People.Page.shape/4`).

  It keeps nothing: its read (`Ash.DataLayer.Simple`) hands the data layer the rows of the page it
  asks for, from `MishkaAutomationWeb.People.Page.rows/5` as its actor, so a page of rows is three
  queries whatever the site holds. `q`, `project` and `kind` keep the people as
  `MishkaAutomation.People.Roster.narrow/3` does; a read of named rows (`id`) reads those alone,
  which is how the table reads one person again.

  The page owns the address (`?q=&project=&filter=`), which the table only reads, and tells the
  table which people a change moved (`MishkaAutomationWeb.People.Heard`), so a change reads and
  draws those rows and no other. How many people a narrowed list holds is
  `MishkaAutomationWeb.People.TablePages`'s.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias Ash.Query.Operator.{Eq, In}
  alias Ash.Query.Ref
  alias MishkaAutomationWeb.People.Page
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @per Page.per()
  @most 50

  mishka_gervaz do
    table do
      identity do
        name :people_rows
        route "/admin/dashboard/automation/people"
        stream_name :people_rows
      end

      source do
        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        column :person do
          static true
          requires [:id, :person]
          label fn -> dgettext("mishka_gervaz", "Person") end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end
        end

        filter :project, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :project, value) end
        end

        filter :kind, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :kind, value) end
        end
      end

      pagination do
        type :load_more
        page_size @per
        max_page_size @most

        ui do
          show_total false
        end
      end

      data_loader do
        pagination MishkaAutomationWeb.People.TablePages
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "pp"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No person matches"), icon: "users"

      error_state message: dgettext_noop("mishka_gervaz", "The people could not be read"),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.PeopleRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The people who take part in Automation on the actor's site, by address, with their numbers: three queries a page."
      primary? true
      argument :q, :string
      argument :project, :string
      argument :kind, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: @per,
                 max_page_size: @most

      prepare build(sort: [:place])

      prepare fn query, context ->
        Ash.Query.before_action(query, &__MODULE__.read_page(&1, context.actor))
      end
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions,
                    permissions: [
                      "admin:dashboard:automation:project",
                      "admin:dashboard:automation:workflow"
                    ]}
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false, public?: true
    attribute :place, :integer, public?: true
    attribute :person, :term, public?: true
  end

  @doc """
  Reads the rows of the page `query` asks for as `actor`, and hands them to the data layer as a
  list that starts at that page. One row more than the page tells whether another follows, and
  `place` keeps the order they were read in: a paged read with no sort is sorted by id.
  """
  @spec read_page(Ash.Query.t(), map()) :: Ash.Query.t()
  def read_page(query, actor) do
    page = query.page || []

    rows =
      for {person, place} <-
            actor
            |> Page.rows(args(query), page[:offset] || 0, (page[:limit] || @most) + 1)
            |> Enum.with_index(),
          do: struct(__MODULE__, id: person.id, place: place, person: person)

    query
    |> Ash.DataLayer.Simple.set_data(rows)
    |> from_first(page)
  end

  @doc "What `query` keeps the people by, as `MishkaAutomation.People.Roster.narrow/3` takes it."
  @spec args(Ash.Query.t()) :: map()
  def args(query) do
    [:q, :project, :kind]
    |> Map.new(&{&1, Ash.Query.get_argument(query, &1)})
    |> Map.put(:ids, ids(query.filter))
  end

  defp from_first(query, []), do: query
  defp from_first(query, page), do: Ash.Query.page(query, Keyword.put(page, :offset, 0))

  defp ids(nil), do: nil

  defp ids(filter) do
    Ash.Filter.find_value(filter, fn
      %In{left: %Ref{attribute: %{name: :id}}, right: ids} -> Enum.to_list(ids)
      %Eq{left: %Ref{attribute: %{name: :id}}, right: id} -> [id]
      _other -> nil
    end)
  end
end
