# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ItemAwayForm do
  @moduledoc """
  "Not its job" (#58): an item goes to another team (`MishkaAutomation.BotItem`'s `:send_on`), or it is closed
  (`:close`), with whoever wrote it told in the person's words, or without a word. The page opens it with
  `own_team_id`, the team that has it, in its `defaults`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{BotItem, BotTeam}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Bots.Page.Act
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :bot_away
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

        field :what, :choice_cards do
          default "send"
          options &Page.away_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "What should happen to it?") end
          end
        end

        field :team_id, :relation do
          resource BotTeam
          display_field :name
          search_field :name
          mode :search
          load &Page.led_teams/2
          visible &__MODULE__.sends?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Which team") end
            placeholder fn -> dgettext("mishka_gervaz", "Search a team") end
            empty_text fn -> dgettext("mishka_gervaz", "No other team with a lead matches") end
          end
        end

        field :say, :textarea do
          max_length 800
          visible &__MODULE__.tells?/1

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "What they are told") end
          end
        end

        field :words, :text do
          max_length 160
          visible &__MODULE__.notes?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Why, for the others") end

            placeholder fn ->
              dgettext("mishka_gervaz", "This is a question for the billing team")
            end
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
      accept [:record_id, :what, :team_id, :say, :words]
      validate present(:team_id), where: [attribute_equals(:what, :send)]
      validate present(:say), where: [attribute_equals(:what, :tell)]
      manual {Act, of: BotItem, action: &__MODULE__.action/1, params: &__MODULE__.params/2}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true

    attribute :what, :atom do
      allow_nil? false
      public? true
      default :send
      constraints one_of: [:send, :tell, :close]
    end

    attribute :team_id, :uuid, public?: true
    attribute :say, :string, public?: true, constraints: [max_length: 800]
    attribute :words, :string, public?: true, constraints: [max_length: 160]
  end

  @doc "Whether another team takes it."
  @spec sends?(map()) :: boolean()
  def sends?(state), do: chosen(state) == "send"

  @doc "Whether whoever wrote it is told why."
  @spec tells?(map()) :: boolean()
  def tells?(state), do: chosen(state) == "tell"

  @doc "Whether the others are told why: what the writer is told stands in the thread already."
  @spec notes?(map()) :: boolean()
  def notes?(state), do: chosen(state) != "tell"

  defp chosen(state), do: state |> FormState.value(:what, "send") |> to_string()

  @doc "The item's action for what was chosen."
  @spec action(Changeset.t()) :: :send_on | :close
  def action(changeset) do
    case Changeset.get_attribute(changeset, :what) do
      :send -> :send_on
      _tell_or_close -> :close
    end
  end

  @doc "What that action takes."
  @spec params(Changeset.t(), BotItem.t()) :: map()
  def params(changeset, _item) do
    given = fn name -> Changeset.get_attribute(changeset, name) end

    case given.(:what) do
      :send -> %{team_id: given.(:team_id), words: given.(:words)}
      :tell -> %{say: given.(:say)}
      :close -> %{words: given.(:words), tell: false}
    end
  end
end
