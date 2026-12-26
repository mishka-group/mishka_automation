# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.TeamEndForm do
  @moduledoc """
  "Archive the team" (#58): what becomes of its bots and of what waits in its mailbox, and why. It cannot be taken
  back, which the window says.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act
  alias MishkaAutomation.BotTeam
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :bot_team_end
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :record_id, :hidden

        field :bots, :select do
          default "keep"
          options &__MODULE__.bots/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Its bots") end
          end
        end

        field :mail, :select do
          default "tell"
          options &__MODULE__.mail/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What waits in its mailbox") end
          end
        end

        field :to_team_id, :relation do
          resource BotTeam
          display_field :name
          search_field :name
          mode :search
          load &Page.teams/2
          visible &__MODULE__.moves?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Which team takes it") end
            placeholder fn -> dgettext("mishka_gervaz", "Search a team") end
            empty_text fn -> dgettext("mishka_gervaz", "No other team matches") end
          end
        end

        field :archive_note, :text do
          required true
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "Another team does this job now") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:record_id, :bots, :mail, :to_team_id, :archive_note]

      manual {Act,
              of: BotTeam, action: :archive, params: [:bots, :mail, :to_team_id, :archive_note]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true

    attribute :bots, :atom do
      public? true
      default :keep
      constraints one_of: [:keep, :archive]
    end

    attribute :mail, :atom do
      public? true
      default :tell
      constraints one_of: [:tell, :move, :close]
    end

    attribute :to_team_id, :uuid, public?: true

    attribute :archive_note, :string do
      allow_nil? false
      public? true
      constraints max_length: 200
    end
  end

  @doc "What becomes of the bots."
  @spec bots(map()) :: [{String.t(), String.t()}]
  def bots(_state),
    do: [
      {dgettext("mishka_gervaz", "Keep each one, on its own"), "keep"},
      {dgettext("mishka_gervaz", "Archive them too"), "archive"}
    ]

  @doc "What becomes of the open items."
  @spec mail(map()) :: [{String.t(), String.t()}]
  def mail(_state),
    do: [
      {dgettext("mishka_gervaz", "Close it and tell whoever wrote it"), "tell"},
      {dgettext("mishka_gervaz", "Give it to another team"), "move"},
      {dgettext("mishka_gervaz", "Close it without a word"), "close"}
    ]

  @doc "Whether another team takes the mail."
  @spec moves?(map()) :: boolean()
  def moves?(state), do: FormState.value(state, :mail, "tell") == "move"
end
