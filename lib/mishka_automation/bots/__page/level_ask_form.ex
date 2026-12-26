# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.LevelAskForm do
  @moduledoc """
  "Ask to go up" of a bot (#59) or a team (#58): why it should get more freedom, and who is asked, one of those who may
  raise levels.

  The page opens it with `defaults`: `record_id`, `about` (`"bot"` or `"team"`), `to_id` and `people`, the choices.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Bot, BotTeam}
  alias MishkaAutomation.Bots.Page.Act

  mishka_gervaz do
    form do
      identity do
        name :bot_ask_up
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
        field :about, :hidden

        field :why, :textarea do
          required true
          max_length 400

          ui do
            label fn -> dgettext("mishka_gervaz", "Why should it get more freedom?") end
            rows 3

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Its answers were right for a month, and nobody had to change one."
              )
            end
          end
        end

        field :to_id, :select do
          required true
          options fn state -> state.defaults[:people] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Ask") end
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
      accept [:record_id, :about, :why, :to_id]
      validate one_of(:about, ~w(bot team))
      manual {Act, of: &__MODULE__.of/1, action: :ask_up, params: [:why, :to_id]}
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true
    attribute :about, :string, allow_nil?: false, public?: true
    attribute :why, :string, allow_nil?: false, public?: true, constraints: [max_length: 400]
    attribute :to_id, :uuid, allow_nil?: false, public?: true
  end

  @doc "What the form is about."
  @spec of(Ash.Changeset.t()) :: module()
  def of(changeset) do
    case Ash.Changeset.get_attribute(changeset, :about) do
      "team" -> BotTeam
      _bot -> Bot
    end
  end
end
