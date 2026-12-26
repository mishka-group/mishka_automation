# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ScopeForm do
  @moduledoc """
  One client's "Change what it may call" (#67): its tool group, read only, calls a minute and how its
  tools are sent (`list_mode`, ADR 0035 point 6), with a reason, saved through `MishkaAutomation.HubClient`'s `:change_scope` as the person on the page,
  so its policies decide (the hub's manage area; a master or staff of the site lets a client change
  things, `MishkaAutomation.Resources.Validations.HubWrites`). The next call of the client uses
  what was saved.

  The page opens it with the client's `client_id` and what it holds now in its `defaults`; the
  answer is the client after the change, its `client`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Hub.KeyWindow

  mishka_gervaz do
    form do
      identity do
        name :hub_scope
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :scope do
          fields [:opened, :group, :read_only, :calls_a_minute, :list_mode, :why]
        end
      end

      layout do
        notice :less_only do
          position {:before_group, :scope}
          type :info
          show_when &KeyWindow.less_only?/1

          content fn _state ->
            dgettext(
              "mishka_gervaz",
              "It acts as someone who may do more than you, so you can only make it do less. More is for them or a master."
            )
          end
        end
      end

      fields do
        field :opened, :hidden

        field :group, :select do
          readonly &KeyWindow.less_only?/1
          mode :search
          page_size 20
          required true
          options &KeyWindow.group_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "MCP") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the MCPs by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No MCP matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The address it may call: one built in, or one this site made."
              )
            end
          end
        end

        field :read_only, :toggle do
          readonly &(KeyWindow.less_only?(&1) and &1.defaults[:read_only] == true)

          ui do
            label fn -> dgettext("mishka_gervaz", "Read only") end

            description &KeyWindow.scope_read_only_text/1
          end
        end

        field :calls_a_minute, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Calls a minute, at most") end
            description &KeyWindow.calls_text/1
          end
        end

        field :list_mode, :choice_cards do
          options &KeyWindow.list_mode_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "How tools are sent") end
          end
        end

        field :why, :textarea do
          required true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "The report now reads posts too") end

            description fn ->
              dgettext("mishka_gervaz", "Kept with the client, beside your name.")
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
      accept [:client_id, :opened, :group, :read_only, :calls_a_minute, :list_mode, :why]
      manual MishkaAutomation.Hub.Page.ScopeForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :client_id, :uuid, allow_nil?: false, public?: true
    attribute :group, :string, allow_nil?: false, public?: true, constraints: [max_length: 40]
    attribute :read_only, :boolean, default: true, public?: true

    attribute :calls_a_minute, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 1, max: 600]

    attribute :list_mode, :atom,
      public?: true,
      constraints: [one_of: MishkaAutomation.HubClient.list_modes()]

    attribute :why, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 300]

    attribute :client, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.HubClient]
  end
end

defmodule MishkaAutomation.Hub.Page.ScopeForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Hub.Page.ScopeForm`: reads the client as the person on the page (in its
  site, or on All sites for a master) and runs `:change_scope` on it with them as the actor.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.{HubClient, Meanwhile}

  @fields [:group, :read_only, :calls_a_minute, :list_mode]

  @doc "What `client` has for each field the form saves."
  @spec kept(struct()) :: map()
  def kept(client), do: Map.take(client, @fields)

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Ash.Changeset.get_attribute(changeset, :client_id)

    with {:ok, client} <- client(id, actor),
         {:ok, changed} <- change(client, changeset, actor) do
      {:ok,
       struct(changeset.resource, %{id: Ash.UUID.generate(), client_id: id, client: changed})}
    end
  end

  defp client(id, %{site_id: nil} = actor),
    do: Ash.get(HubClient, id, action: :master_get, actor: actor)

  defp client(id, actor), do: Ash.get(HubClient, id, actor: actor, tenant: actor.site_id)

  defp change(client, changeset, actor) do
    get = &Ash.Changeset.get_attribute(changeset, &1)

    with {:ok, mine} <-
           Meanwhile.mine(get.(:opened), Map.new(@fields, &{&1, get.(&1)}), kept(client)) do
      client
      |> Ash.Changeset.for_update(:change_scope, Map.put(mine, :why, get.(:why)),
        actor: actor,
        tenant: client.site_id
      )
      |> Ash.update()
    end
  end
end
