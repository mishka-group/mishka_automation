# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubSignInAdmin do
  @moduledoc """
  The admin pages' half of `MishkaAutomation.HubSignIn` (#66, #182): the table of people signed
  in at outside servers, drawn on One server's Sign-ins tab (kept to the server, its hidden
  `server` filter) and on One person's Agent access tab (kept to the person, `person`).

  ## The reads

  `:sign_in_list` reads one site's sign-ins with tokens (a sign-in still in progress is not one),
  `:master_sign_in_list` every site's (a master on All sites), the newest first, a page at a time.
  `server` and `person` keep one server's or one person's. Each row loads its person as the reader
  may see them (`user_text`; on All sites the account itself) and its server's name, in the read's
  own queries (`MishkaAutomation.Resources.Preparations.HubSignInRows`).

  ## Live

  A sign-in kept, refreshed or ended publishes `automation:hub_sign_ins:<site_id>:created`
  (`…:updated`, `…:destroyed`) and the same without the site for a master, which the table
  follows: a new sign-in slides in, an ended one leaves.
  """

  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    extensions: [MishkaGervaz.Resource],
    notifiers: [Ash.Notifier.PubSub]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Calculations.PersonText
  alias MishkaAutomation.Resources.Preparations.HubSignInRows
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :sign_in_list do
      description "One site's sign-ins at outside servers, the newest first, a page at a time; `server` and `person` keep one server's or one person's."
      argument :server, :uuid
      argument :person, :uuid
      filter expr(not is_nil(sealed_token))

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubSignInRows
    end

    read :master_sign_in_list do
      description "Every site's sign-ins at outside servers, the newest first, a page at a time: a master on All sites."
      multitenancy :bypass
      argument :server, :uuid
      argument :person, :uuid
      validate {TenantContext, require_master: true}
      filter expr(not is_nil(sealed_token))

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      prepare HubSignInRows
    end
  end

  pub_sub do
    publish_all :create, [[nil, :site_id], "created"]
    publish_all :update, [[nil, :site_id], "updated"]
    publish_all :destroy, [[nil, :site_id], "destroyed"]
  end

  calculations do
    calculate :user_text, :string, {PersonText, relationship: :user} do
      public? true
      description "Whose sign-in it is, as the reader may see them."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :hub_sign_ins
        route "/admin/dashboard/automation/hub"
        stream_name :hub_sign_ins
      end

      source do
        actions do
          read {:master_sign_in_list, :sign_in_list}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :person do
          static true
          requires [:id, :site_id, :user_id, :server_id, :inserted_at, :last_used_at, :expires_at]
          label fn -> dgettext("mishka_gervaz", "Signed in") end
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end
      end

      filters do
        filter :server, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :server, value)
          end
        end

        filter :person, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :person, value)
          end
        end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:hub_sign_ins"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nobody is signed in"), icon: "lock"

      error_state message: dgettext_noop("mishka_gervaz", "The sign-ins could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.HubSignInRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
