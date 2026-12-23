# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GatheredItem do
  @moduledoc """
  The events one gathered run holds (`MishkaAutomation.Triggers.Gather`), as the gervaz table of the
  run page's "Its events" window: 20 at a time, in the order they came, with a search in what they
  hold. It keeps nothing: its read (`Ash.DataLayer.Simple`) reads the run's input as the actor, in
  the LiveView's own process (gervaz's `read_in_process`), so a person who may not see the run reads
  nothing, and a value under a name that reads like a secret is hidden, as on the run's page.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Run
  alias MishkaAutomation.Run.Export
  alias MishkaAutomationWeb.Run.EventCells

  mishka_gervaz do
    table do
      identity do
        name :gathered_items
        route "/admin/dashboard/automation/runs"
        stream_name :gathered_items
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        default_sort position: :asc

        column :position do
          static true
          requires [:id, :position]
          label fn -> dgettext("mishka_gervaz", "Event") end
          render &EventCells.number/1

          ui do
            width "72px"
          end
        end

        column :event do
          static true
          requires [:event]
          label fn -> dgettext("mishka_gervaz", "What it holds") end
          render &EventCells.event/1
        end
      end

      filters do
        filter :run, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :run_id, value) end
        end

        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the events…") end
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 100

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "This run holds no events."),
                  filtered_message: dgettext_noop("mishka_gervaz", "No event matches"),
                  icon: "bolt"

      error_state message: dgettext_noop("mishka_gervaz", "Its events could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      url_sync do
        enabled false
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The events a gathered run holds, in the order they came, with a search in what they hold."
      primary? true
      argument :run_id, :uuid
      argument :q, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 100

      prepare fn query, context ->
        query
        |> Ash.Query.get_argument(:run_id)
        |> __MODULE__.rows(Ash.Query.get_argument(query, :q), context.actor)
        |> case do
          {:ok, rows} -> Ash.DataLayer.Simple.set_data(query, rows)
          {:error, error} -> Ash.Query.add_error(query, error)
        end
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :position, :integer, public?: true
    attribute :event, :term, public?: true
  end

  @doc """
  The events of the run `run_id` that hold `search`, for `actor`: none of a run that gathered none
  or that the actor may not read.
  """
  @spec rows(String.t() | nil, String.t() | nil, map() | nil) ::
          {:ok, [struct()]} | {:error, term()}
  def rows(nil, _search, _actor), do: {:ok, []}
  def rows(_run_id, _search, nil), do: {:ok, []}

  def rows(run_id, search, actor) do
    Run
    |> Ash.Query.for_read(:read_any, %{}, actor: actor)
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:id, :gathered, :input])
    |> Ash.read_one()
    |> case do
      {:ok, run} -> {:ok, run |> events() |> held(search && String.downcase(search))}
      {:error, error} -> {:error, error}
    end
  end

  defp events(%{id: id, gathered: count, input: %{"items" => items}}) when is_integer(count),
    do: items |> Enum.with_index(1) |> Enum.map(&row(&1, id))

  defp events(_none), do: []

  defp row({event, position}, run_id),
    do:
      struct(__MODULE__,
        id: "#{run_id}-#{position}",
        position: position,
        event: Export.shown(event)
      )

  defp held(rows, empty) when empty in [nil, ""], do: rows

  defp held(rows, search),
    do: Enum.filter(rows, &(&1.event |> JSON.encode!() |> String.downcase() =~ search))
end
