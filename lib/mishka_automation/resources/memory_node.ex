# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryNode do
  @moduledoc """
  The rows of the Control room's Nodes tab (#142, ADR 0017), a master's only: one a server heard in
  the last five seconds (`MishkaAutomation.Memory.Nodes`), with its runs in flight against its cap,
  its starts a second, refused this minute, schedulers, live plans kept and whether it takes
  memory runs. It keeps nothing: its read (`Ash.DataLayer.Simple`) reads one ETS table in the
  LiveView's own process (gervaz's `read_in_process`). Anyone but a master reads nothing.

  The numbers reach a drawn row each second (`MishkaAutomationWeb.Control.MemoryNodes`), which
  reads it again; a server that joins or goes reads the table again.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory.Nodes
  alias MishkaAutomationWeb.Control.MemoryNodes

  mishka_gervaz do
    table do
      identity do
        name :memory_nodes
        route "/admin/dashboard/automation/control"
        stream_name :memory_nodes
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
        column :id do
          static true
          requires [:id, :here?, :closed?]
          label fn -> dgettext("mishka_gervaz", "Server") end
          render &MemoryNodes.name_cell/1
        end

        column :in_flight do
          static true
          requires [:in_flight, :cap]
          label fn -> dgettext("mishka_gervaz", "In flight") end
          render &MemoryNodes.in_flight_cell/1
        end

        column :per_second do
          static true
          requires [:per_second, :refused]
          label fn -> dgettext("mishka_gervaz", "Starts a second") end
          render &MemoryNodes.rate_cell/1
        end

        column :schedulers do
          static true
          requires [:schedulers, :plans]
          label fn -> dgettext("mishka_gervaz", "Schedulers") end
          render &MemoryNodes.schedulers_cell/1
        end

        column :actions do
          static true
          requires [:id, :closed?, :in_flight]
          label fn -> "" end
          render &MemoryNodes.actions_cell/1

          ui do
            width "max-content"
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        enabled false
      end

      empty_state message:
                    dgettext_noop("mishka_gervaz", "No server sent its memory numbers yet."),
                  icon: "server"

      error_state message: dgettext_noop("mishka_gervaz", "The servers could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The servers heard in the last five seconds, for a master."
      primary? true

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 50

      prepare fn query, context ->
        Ash.DataLayer.Simple.set_data(query, __MODULE__.rows(context.actor))
      end
    end
  end

  attributes do
    attribute :id, :string do
      primary_key? true
      allow_nil? false
      public? true
    end

    attribute :here?, :boolean, public?: true, default: false
    attribute :in_flight, :integer, public?: true, default: 0
    attribute :cap, :integer, public?: true, default: 0
    attribute :per_second, :integer, public?: true, default: 0
    attribute :refused, :integer, public?: true, default: 0
    attribute :schedulers, :integer, public?: true, default: 0
    attribute :plans, :integer, public?: true, default: 0
    attribute :closed?, :boolean, public?: true, default: false
  end

  @doc "The servers heard in the last five seconds, by name, for a master; nothing for anyone else."
  @spec rows(map() | nil) :: [struct()]
  def rows(actor) do
    case MishkaCmsCore.Accounts.AdminSite.master?(actor) do
      true -> Enum.map(Nodes.list(), &row/1)
      false -> []
    end
  end

  defp row(level) do
    struct(__MODULE__,
      id: to_string(level.node),
      here?: level.node == node(),
      in_flight: level.in_flight,
      cap: level.cap,
      per_second: level.per_second,
      refused: level.refused,
      schedulers: level.schedulers,
      plans: level.plans,
      closed?: level.closed?
    )
  end
end
