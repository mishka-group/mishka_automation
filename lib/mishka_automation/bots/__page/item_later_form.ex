# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.ItemLaterForm do
  @moduledoc """
  "Come back later" (#58): when an item is the bot's again, in the site's time zone: in an hour, tomorrow or next
  Monday at nine, on a day at nine, or when something else wakes the bot.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Bots.Page.Act
  alias MishkaAutomation.Knowledge.Sources, as: Clock
  alias MishkaAutomation.Run.List, as: Runs
  alias MishkaAutomationWeb.FormState

  @nine 9 * 3600

  mishka_gervaz do
    form do
      identity do
        name :bot_later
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

        field :at, :select do
          required true
          default "tomorrow"
          options &__MODULE__.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When") end
          end
        end

        field :day, :date do
          visible &__MODULE__.a_day?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The day") end
            description fn -> dgettext("mishka_gervaz", "At nine in the morning.") end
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
      accept [:record_id, :at, :day]
      validate present(:day), where: [attribute_equals(:at, "day")]
      manual {Act, of: BotItem, action: :later, params: &__MODULE__.params/2}
    end
  end

  validations do
    validate one_of(:at, ~w(hour tomorrow monday day change))
  end

  attributes do
    uuid_primary_key :id
    attribute :record_id, :uuid, allow_nil?: false, public?: true

    attribute :at, :string do
      allow_nil? false
      public? true
      default "tomorrow"
    end

    attribute :day, :date, public?: true
  end

  @doc "When it may come back."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(_state),
    do: [
      {dgettext("mishka_gervaz", "In an hour"), "hour"},
      {dgettext("mishka_gervaz", "Tomorrow at 09:00"), "tomorrow"},
      {dgettext("mishka_gervaz", "Next Monday at 09:00"), "monday"},
      {dgettext("mishka_gervaz", "On a day I pick"), "day"},
      {dgettext("mishka_gervaz", "When something else wakes the bot"), "change"}
    ]

  @doc "Whether the form asks for a day."
  @spec a_day?(map()) :: boolean()
  def a_day?(state), do: FormState.value(state, :at, "tomorrow") == "day"

  @doc "The moment the form names, as the item's `:later` takes it."
  @spec params(Changeset.t(), BotItem.t()) :: map()
  def params(changeset, item) do
    at = Changeset.get_attribute(changeset, :at)
    %{not_before: moment(at, Changeset.get_attribute(changeset, :day), item.site_id)}
  end

  defp moment("change", _day, _site_id), do: nil
  defp moment("hour", _day, _site_id), do: DateTime.add(DateTime.utc_now(), 1, :hour)
  defp moment("tomorrow", _day, site_id), do: at_nine(1, site_id)

  defp moment("monday", _day, site_id),
    do: at_nine(8 - Date.day_of_week(MishkaAutomation.Spend.today(site_id)), site_id)

  defp moment("day", day, site_id),
    do: day |> Date.diff(MishkaAutomation.Spend.today(site_id)) |> at_nine(site_id)

  defp at_nine(days, site_id),
    do:
      DateTime.utc_now()
      |> Clock.day_start(Runs.zone(site_id), days)
      |> DateTime.add(@nine, :second)
end
