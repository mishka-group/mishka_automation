# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.LessonRow do
  @moduledoc """
  The rows of the Lessons section of Checks and learning (#338): the lessons of one tab
  (`MishkaAutomation.Learning.Lessons.tabs/0`, the table's `tab` filter) on the reader's site, or on every site for a
  master on All sites, kept to what its other filters say (`MishkaAutomation.Learning.LessonPick`), ten at a
  time, each as `MishkaAutomation.Learning.Lessons.rows/3` shapes it (`lesson`).

  It keeps nothing: its read (`Ash.DataLayer.Simple`) hands the data layer the rows of the page it
  asks for, read as its actor. A read of named rows (`id`) reads those alone. The section
  (`MishkaAutomationWeb.Checks.Lessons`) owns the tab and tells the table when a lesson moved.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Learning.Lessons
  alias MishkaAutomation.LessonEvidence
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @per 10
  @most 50

  mishka_gervaz do
    table do
      identity do
        name :lesson_rows
        route "/admin/dashboard/automation/checks"
        stream_name :lesson_rows
      end

      source do
        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        column :lesson do
          static true
          requires [:id, :tab, :lesson]
          label fn -> dgettext("mishka_gervaz", "Lesson") end
        end
      end

      filters do
        filter :tab, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :tab, value) end
        end

        filter :q, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end
        end

        filter :workflow, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :workflow, value) end
        end

        filter :step, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :step, value) end
        end

        filter :check, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :check, value) end
        end

        filter :kind, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :kind, value) end
        end

        filter :worse, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :worse, value) end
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

      url_sync do
        mode :read_only
        params [:filters]
        prefix "ls"
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No lesson is here"), icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The lessons could not be read"),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.LessonRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The lessons of one tab of Checks and learning on the actor's site, or on every site for a master on All sites, the newest first: three reads a page."
      primary? true

      argument :tab, :atom do
        default :proposed
        constraints one_of: Lessons.tabs()
      end

      argument :q, :string, constraints: [max_length: 80]
      argument :workflow, :uuid
      argument :step, :string, constraints: [max_length: 200]
      argument :check, :string, constraints: [max_length: 120]
      argument :kind, :atom, constraints: [one_of: LessonEvidence.kinds()]
      argument :worse, :boolean, default: false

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
      authorize_if {AccessPermissions, permissions: Lessons.readers()}
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :uuid, primary_key?: true, allow_nil?: false, public?: true
    attribute :place, :integer, public?: true
    attribute :tab, :atom, public?: true
    attribute :lesson, :term, public?: true
  end

  @doc """
  Reads the rows of the page `query` asks for as `actor`, and hands them to the data layer as a list
  that starts at that page. One row more than the page tells whether another follows, and `place`
  keeps the order they were read in. With nobody there is none.
  """
  @spec read_page(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def read_page(query, %{} = actor) do
    page = query.page || []
    tab = Ash.Query.get_argument(query, :tab)

    rows =
      for {lesson, place} <-
            actor
            |> Lessons.rows(tab,
              offset: page[:offset] || 0,
              limit: (page[:limit] || @most) + 1,
              ids: Reads.ids(query),
              kept: Map.take(query.arguments, [:q, :workflow, :step, :check, :kind, :worse])
            )
            |> Enum.with_index(),
          do: struct(__MODULE__, id: lesson.id, place: place, tab: tab, lesson: lesson)

    query
    |> Ash.DataLayer.Simple.set_data(rows)
    |> from_first(page)
  end

  def read_page(query, _nobody), do: Ash.DataLayer.Simple.set_data(query, [])

  defp from_first(query, []), do: query
  defp from_first(query, page), do: Ash.Query.page(query, Keyword.put(page, :offset, 0))
end
