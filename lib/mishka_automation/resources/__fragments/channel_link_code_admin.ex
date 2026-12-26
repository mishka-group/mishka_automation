# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin do
  @moduledoc """
  The form "Make a link code for <platform>" of the channel page (#60), over
  `MishkaAutomation.ChannelLinkCode` `:make`. The page opens it with the `accounts` to pick from, the `site_id`
  and the first choices in its `defaults`, and shows the code of the saved row once.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Channels.PeoplePicker

  mishka_gervaz do
    form do
      identity do
        name :channel_link_code
      end

      source do
        actions do
          create {:master_make, :make}
          read {:master_read, :read}
        end

        access :update, false
      end

      fields do
        field :account_id, :select do
          required true
          options fn state -> state.defaults[:accounts] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Account") end
          end
        end

        field :user_id, :relation do
          required true
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          load_action :read
          load &PeoplePicker.of_site/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Person") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Yourself, or somebody who may do no more on this site than you."
              )
            end
          end
        end

        field :minutes, :select do
          virtual true
          default "15"

          options fn _state ->
            [
              {dgettext("mishka_gervaz", "15 minutes"), "15"},
              {dgettext("mishka_gervaz", "1 hour"), "60"},
              {dgettext("mishka_gervaz", "24 hours"), "1440"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "It ends after") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
