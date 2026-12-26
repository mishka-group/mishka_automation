# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.MailSearch do
  @moduledoc """
  "Search the mailbox…" of a team (#58): one text box, never saved. What is typed goes to the page as `{:bots_q, text}`
  (`MishkaAutomation.Bots.Search.typed/2`), which puts it in its address.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :bot_mail_search
      end

      source do
        actions do
          create :search
          read :read
        end

        access :update, false
      end

      fields do
        field :q, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Search the mailbox") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the mailbox…") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Bots.Search.typed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  lua do
    expose? false
  end

  actions do
    defaults [:read]

    create :search do
      description "The words typed; nothing is saved."
      accept [:q]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :q, :string, public?: true, constraints: [max_length: 120]
  end
end
