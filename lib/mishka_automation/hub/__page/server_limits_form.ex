# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ServerLimitsForm do
  @moduledoc """
  One outside server's "Change the limits" (#66, design board Server): what the hub does before and
  around every call to it, saved through `MishkaAutomation.HubServer`'s `:limits` as the person on
  the page, so its policies and its ranges decide. The server's address, sign-in and tools stay as
  they are, so nothing is read again.

  The page opens it with `defaults/1` of the server; the answer is the server after the change, its
  `server`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Meanwhile

  @limits [:calls_a_minute, :give_up_after, :stop_after, :try_again_after, :shorten_after]

  @doc "The limits the form changes."
  @spec limits() :: [atom()]
  def limits, do: @limits

  @doc "What the form opens with: the `server` and its limits now."
  @spec defaults(struct()) :: map()
  def defaults(server) do
    limits = Map.take(server, @limits)
    Map.merge(limits, %{server_id: server.id, opened: Meanwhile.opened(limits)})
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_server_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :limits do
          fields [
            :opened,
            :calls_a_minute,
            :give_up_after,
            :stop_after,
            :try_again_after,
            :shorten_after
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :calls_a_minute, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute, for one caller") end
            description fn -> dgettext("mishka_gervaz", "1 to 6,000.") end
          end
        end

        field :give_up_after, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Give up after (seconds)") end
            description fn -> dgettext("mishka_gervaz", "1 to 300.") end
          end
        end

        field :stop_after, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Stop calling it after (failures in a row)") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "1 to 50. The circuit breaker: the server then shows as unreachable."
              )
            end
          end
        end

        field :try_again_after, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Try again after (seconds)") end
            description fn -> dgettext("mishka_gervaz", "5 to 3,600.") end
          end
        end

        field :shorten_after, :number do
          required true

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Shorten an answer longer than (tokens)") end

            description fn ->
              dgettext("mishka_gervaz", "500 to 50,000. The model gets the start and the end.")
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:server_id, :opened | @limits]
      manual MishkaAutomation.Hub.Page.ServerLimitsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :server_id, :uuid, allow_nil?: false, public?: true

    attribute :calls_a_minute, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 1, max: 6000]

    attribute :give_up_after, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 1, max: 300]

    attribute :stop_after, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 1, max: 50]

    attribute :try_again_after, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 5, max: 3600]

    attribute :shorten_after, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 500, max: 50_000]

    attribute :server, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.HubServer]
  end
end

defmodule MishkaAutomation.Hub.Page.ServerLimitsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Hub.Page.ServerLimitsForm`: reads the server as the person on the page (in
  its site, or on All sites for a master) and runs `:limits` on it with them as the actor.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Hub.Page.ServerLimitsForm
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Meanwhile

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Ash.Changeset.get_attribute(changeset, :server_id)
    typed = Map.new(ServerLimitsForm.limits(), &{&1, Ash.Changeset.get_attribute(changeset, &1)})
    opened = Ash.Changeset.get_attribute(changeset, :opened)

    with {:ok, server} <- Servers.of_person(id, actor),
         {:ok, limits} <- Meanwhile.mine(opened, typed, Map.take(server, Map.keys(typed))),
         {:ok, changed} <-
           server
           |> Ash.Changeset.for_update(:limits, limits, actor: actor, tenant: server.site_id)
           |> Ash.update() do
      {:ok,
       struct(changeset.resource, %{id: Ash.UUID.generate(), server_id: id, server: changed})}
    end
  end
end
