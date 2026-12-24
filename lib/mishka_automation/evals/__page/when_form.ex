# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.WhenForm do
  @moduledoc """
  "When evals run" on the Evals page (#329, design board Evals) as mishka_gervaz declares it:
  whether the suites run each night and at which hour of the site's time zone
  (`MishkaAutomation.Evals.Night`), saved as one of Automation's settings, so it takes the settings
  area. The other changes that will start a run are shown and cannot be switched yet, each with
  what it waits for.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Night
  alias MishkaAutomation.Evals.Page.WhenForm
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :eval_when
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :when do
          fields [:prompt, :tool, :night, :hour, :plugin, :tell, :cap]
        end
      end

      fields do
        field :prompt, :toggle do
          readonly true

          ui do
            label fn ->
              dgettext("mishka_gervaz", "On a new prompt version, lesson or skill")
            end

            note fn -> dgettext("mishka_gervaz", "Comes with the prompt versions.") end
          end
        end

        field :tool, :toggle do
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "When a tool or its policy changes") end
            note fn -> dgettext("mishka_gervaz", "Comes with the cases of agents and tools.") end
          end
        end

        field :night, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Every night") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "A night with no change asks no model. Once a week it asks anyway."
              )
            end
          end
        end

        field :hour, :select do
          default "2"
          options &WhenForm.hours/1
          visible &WhenForm.night?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The night run starts at") end
            description &WhenForm.zone_text/1
          end
        end

        field :plugin, :toggle do
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "When a plugin is updated") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Comes with the cases plugins ship for a release. Until then they run in the night."
              )
            end
          end
        end

        field :tell, :text do
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell about a failure") end
            placeholder fn -> dgettext("mishka_gervaz", "Nobody yet") end

            description fn ->
              dgettext("mishka_gervaz", "Comes with the messages of a run that got worse.")
            end
          end
        end

        field :cap, :number do
          visible &WhenForm.night?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A night run may cost at most") end
            suffix "USD"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It stops when it would cost more, and says which cases did not run."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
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
      description "Keeps the site's night of the evals, as the person."
      accept [:night, :hour, :cap]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :prompt, :boolean, public?: true
    attribute :tool, :boolean, public?: true
    attribute :night, :boolean, public?: true, allow_nil?: false, default: true

    attribute :hour, :integer,
      public?: true,
      allow_nil?: false,
      default: 2,
      constraints: [min: 0, max: 23]

    attribute :plugin, :boolean, public?: true
    attribute :tell, :string, public?: true

    attribute :cap, :decimal,
      public?: true,
      default: Decimal.new(3),
      constraints: [min: 0, max: 1000]
  end

  @doc "The hours the design offers, with the one kept now when it is another."
  @spec hours(map()) :: [{String.t(), String.t()}]
  def hours(state) do
    kept = state |> Map.get(:defaults) |> Kernel.||(%{}) |> Map.get(:hour, "2")

    [kept | ~w(1 2 3 4)]
    |> Enum.map(&String.to_integer/1)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&{Night.clock(&1), to_string(&1)})
  end

  @doc "Whether the suites run each night, as the form stands."
  @spec night?(map()) :: boolean()
  def night?(state), do: to_string(FormState.value(state, :night, true)) in ["true", "on"]

  @doc "The time zone the hour is said in."
  @spec zone_text(map()) :: String.t()
  def zone_text(%{current_user: user}),
    do:
      dgettext("mishka_gervaz", "In the time zone of the site, {$zone}.",
        zone: Night.zone(user && user.site_id)
      )
end

defmodule MishkaAutomation.Evals.Page.WhenForm.Save do
  @moduledoc """
  Keeps what `MishkaAutomation.Evals.Page.WhenForm` says (`MishkaAutomation.Evals.Night.put/3`), as the
  person on the page: for their site, or for every site that has no night of its own when a master
  on All sites saves it.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Evals.Night

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    night = Changeset.get_attribute(changeset, :night)
    hour = Changeset.get_attribute(changeset, :hour)

    cap = Changeset.get_attribute(changeset, :cap) || Night.of(actor.site_id).cap
    kept = %{id: Ash.UUID.generate(), night: night, hour: hour, cap: cap}

    with {:ok, _kept} <- Night.put(actor, actor.site_id, %{on?: night, hour: hour, cap: cap}),
         do: {:ok, struct(changeset.resource, kept)}
  end
end
