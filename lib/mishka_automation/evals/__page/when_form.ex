# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.WhenForm do
  @moduledoc """
  "When evals run" on the Evals page (#329, design board Evals) as mishka_gervaz declares it:
  whether the suites run each night and at which hour of the site's time zone
  (`MishkaAutomation.Evals.Night`), saved as one of Automation's settings, so it takes the settings
  area. What a run costs at most and who hears of a night that fell are kept beside them. A changed
  prompt or skill is always tried and cannot be switched off; the runs after a tool or a plugin changed
  (`MishkaAutomation.Evals.AfterChange`) can.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Night
  alias MishkaAutomation.Evals.Page.WhenForm
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.FormState

  # What a night may cost.
  @least_usd 0
  @most_usd 1000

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
          default true

          ui do
            label fn ->
              dgettext("mishka_gervaz", "On a new prompt version, lesson or skill")
            end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Always: a prompt at its publish, a skill before its version is live."
              )
            end
          end
        end

        field :tool, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "When a tool or its policy changes") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "The suites whose work may call it, such as MCP hub and your workflows'. One set to run only by hand waits for you."
              )
            end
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
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "When a plugin is updated") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "The suites with its cases, steps or tools, once the CMS starts with the new version."
              )
            end
          end
        end

        field :tell, :select do
          default "owner"
          options &WhenForm.tells/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell about a failure") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Once a night, when one got worse. A part nobody owns, such as Knowledge search, tells the site's owner."
              )
            end
          end
        end

        field :cap, :number do
          visible &WhenForm.night?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A night run may cost at most") end
            suffix "USD"

            description &WhenForm.cap_text/0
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
      accept [:night, :hour, :cap, :tell, :tool, :plugin]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :prompt, :boolean, public?: true
    attribute :tool, :boolean, public?: true, allow_nil?: false, default: true
    attribute :night, :boolean, public?: true, allow_nil?: false, default: true

    attribute :hour, :integer,
      public?: true,
      allow_nil?: false,
      default: 2,
      constraints: [min: 0, max: 23]

    attribute :plugin, :boolean, public?: true, allow_nil?: false, default: true

    attribute :tell, :atom,
      public?: true,
      allow_nil?: false,
      default: :owner,
      constraints: [one_of: [:owner, :site, :both]]

    attribute :cap, :decimal,
      public?: true,
      default: Decimal.new(3),
      constraints: [min: @least_usd, max: @most_usd]
  end

  @doc "What it takes, as the save checks it, and what it does."
  @spec cap_text() :: String.t()
  def cap_text do
    stops =
      dgettext(
        "mishka_gervaz",
        "It stops when it would cost more, and says which cases did not run."
      )

    Words.range(@least_usd, @most_usd) <> " " <> stops
  end

  @doc "Who may be told of a night that fell (`MishkaAutomation.Evals.NightNotice`)."
  @spec tells() :: [{String.t(), String.t()}]
  def tells,
    do: [
      {dgettext("mishka_gervaz", "The owner of the part"), "owner"},
      {dgettext("mishka_gervaz", "The site's owner"), "site"},
      {dgettext("mishka_gervaz", "Both"), "both"}
    ]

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
        zone: SiteClock.zone_name(Night.zone(user && user.site_id))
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

  @fields ~w(night hour cap tell tool plugin)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    kept = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    cap = kept.cap || Night.of(actor.site_id).cap

    night = %{
      on?: kept.night,
      hour: kept.hour,
      cap: cap,
      tell: kept.tell,
      on_tool?: kept.tool,
      on_plugin?: kept.plugin
    }

    with {:ok, _kept} <- Night.put(actor, actor.site_id, night) do
      kept = Map.merge(kept, %{id: Ash.UUID.generate(), cap: cap})
      {:ok, struct(changeset.resource, kept)}
    end
  end
end
