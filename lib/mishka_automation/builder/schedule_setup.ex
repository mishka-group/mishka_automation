# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ScheduleSetup do
  @moduledoc """
  The Setup of a schedule in the builder (`MishkaAutomation.Workflow.Trigger.Schedule`): how often it
  starts, with the day and the time, or a cron line of one's own; its time zone; and what a missed time
  does. The draft keeps the cron line (`MishkaAutomation.Triggers.HowOften`). Under the fields stand the
  next three starts. Saved as it is typed (`MishkaAutomation.Builder.Typed`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, ScheduleSetup, SetupForm, Typed}
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Triggers.{HowOften, TriggerForm}
  alias MishkaAutomationWeb.FormState
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @asked ~w(how_often weekday at cron timezone missed)

  mishka_gervaz do
    form do
      identity do
        name :schedule_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :how_often, :select do
          readonly &AskSetup.looking?/1
          options &WorkflowParts.how_often_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "How often") end
            placeholder fn -> dgettext("mishka_gervaz", "Choose") end
          end
        end

        field :weekday, :select do
          default "1"
          readonly &AskSetup.looking?/1
          visible &(ScheduleSetup.often(&1) == "week")
          options &HowOften.weekdays/0

          ui do
            label fn -> dgettext("mishka_gervaz", "On") end
          end
        end

        field :at, :select do
          default "02:00"
          mode :search
          readonly &AskSetup.looking?/1
          visible &(ScheduleSetup.often(&1) in ["day", "week"])
          options &HowOften.times(&1.defaults[:at])

          ui do
            label fn -> dgettext("mishka_gervaz", "At") end
          end
        end

        field :cron, :text do
          readonly &AskSetup.looking?/1
          visible &(ScheduleSetup.often(&1) == "cron")

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Cron line") end
            placeholder "0 9 * * 1"
          end
        end

        field :timezone, :select do
          mode :search
          readonly &AskSetup.looking?/1
          options &WorkflowParts.timezone_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Time zone") end
          end
        end

        field :missed, :select do
          readonly &AskSetup.looking?/1
          options &TriggerForm.missed_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "When the server missed a time") end
          end
        end
      end

      layout do
        notice :next_starts do
          position :before_submit
          type :neutral
          content &ScheduleSetup.note/1
        end
      end

      hooks do
        on_validate &ScheduleSetup.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @impl SetupForm
  def values(settings) do
    asked = HowOften.asked(settings)

    %{
      how_often: asked["how_often"],
      weekday: asked["weekday"] || "1",
      at: asked["at"] || "02:00",
      cron: asked["cron"],
      timezone: asked["timezone"] || "Etc/UTC",
      missed: asked["missed"] || "once"
    }
  end

  @impl SetupForm
  def ops(id, values, %{path: path} = defaults) do
    settings =
      defaults[:settings]
      |> Shapes.to_data()
      |> Map.merge(Map.take(values, @asked))
      |> HowOften.kept()
      |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    [%{"kind" => "set_data", "id" => id, "path" => path, "value" => settings}]
  end

  @doc """
  The form's `on_validate` hook: a day, a time or a line that has just come up is what is kept, so the
  form shows it, then `MishkaAutomation.Builder.Typed.changed/2`.
  """
  @spec changed(map(), map()) :: map()
  def changed(%{"form" => %{} = typed} = params, state),
    do: Typed.changed(%{params | "form" => HowOften.filled(typed, held(state))}, state)

  def changed(params, state), do: Typed.changed(params, state)

  @doc "How often, as the form of `state` has it now."
  @spec often(map()) :: String.t() | nil
  def often(state), do: FormState.value(state, :how_often, nil)

  @doc "The line under the fields (`MishkaAutomation.Triggers.HowOften.note/1`)."
  @spec note(map()) :: String.t()
  def note(state), do: state |> held() |> HowOften.note()

  defp held(state) do
    for key <- @asked,
        value = FormState.value(state, String.to_existing_atom(key), nil),
        value not in [nil, ""],
        into: %{},
        do: {key, value}
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:how_often, :weekday, :at, :cron, :timezone, :missed]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :how_often, :string, public?: true
    attribute :weekday, :string, public?: true
    attribute :at, :string, public?: true
    attribute :cron, :string, public?: true, constraints: [max_length: 120]
    attribute :timezone, :string, public?: true
    attribute :missed, :string, public?: true
  end
end
