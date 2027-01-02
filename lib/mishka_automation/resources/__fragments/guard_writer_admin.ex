# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.GuardWriterAdmin do
  @moduledoc """
  The writers a person knows at one door (`MishkaAutomation.GuardWriter`, #392), in the "Known writers" window of a workflow's
  Triggers tab (`MishkaAutomationWeb.Triggers.LimitsWindow`): a live gervaz table kept to one trigger
  (`fixed_filters: %{trigger: id}`), searched by name, the newest first, and the form that adds one.

  The window hands the form the trigger and its kind (`defaults: %{trigger_id:, site_id:, door:}`), which it never posts: at a CMS event a
  person of the trigger's site is picked, at a webhook their name is typed as the other system sends it. A master reads and adds
  for any site, each on the trigger's own.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :guard_list do
      description "The known writers of one site's doors, the newest first, a page at a time."
      prepare build(sort: [inserted_at: :desc, id: :desc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_guard_list do
      description "The known writers of every site's doors: a master."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare build(sort: [inserted_at: :desc, id: :desc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_get do
      description "One known writer of any site, for a master."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :guard_writer
      end

      source do
        actions do
          create {:master_add, :add}
          read {:master_get, :read}
        end

        access :update, false
      end

      fields do
        field :site_id, :hidden do
          restricted true
          show_on :create
        end

        field :trigger_id, :hidden do
          restricted true
          show_on :create
        end

        field :user_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &Pickers.site_people/2
          visible fn state -> state.defaults[:door] != "webhook" end

          ui do
            label fn -> dgettext("mishka_gervaz", "The person") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            description fn ->
              dgettext("mishka_gervaz", "Somebody with an account on this site.")
            end
          end
        end

        field :name, :text do
          visible fn state -> state.defaults[:door] == "webhook" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Their name in the other system") end
            placeholder "octocat"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Exactly as it stands in the field that says who wrote it. Capitals make no difference."
              )
            end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    table do
      identity do
        name :guard_writers
        route "/admin/dashboard/automation/workflows"
        stream_name :guard_writers
      end

      source do
        actions do
          read {:master_guard_list, :guard_list}
          get {:master_get, :read}
        end
      end

      columns do
        column :name do
          static true
          requires [:id, :site_id, :trigger_id, :name, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Name") end
        end
      end

      filters do
        filter :trigger, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.filter(query, trigger_id == ^value) end
        end

        filter :q, :text do
          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(string_downcase(name), string_downcase(^value)))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by name…") end
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:guard_writer"
        events ["created", "destroyed"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nobody is known yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No name matches."),
                  icon: "user"

      error_state message: dgettext_noop("mishka_gervaz", "The writers could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.GuardWriterRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
