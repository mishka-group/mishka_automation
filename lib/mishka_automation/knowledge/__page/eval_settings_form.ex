# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.EvalSettingsForm do
  @moduledoc """
  The Settings tab of Knowledge's eval suite (#242, design board Suite): its name, what it
  proves, its bar (the share of cases that must pass), what a failure stops, when it runs by
  itself, after how many new notes, and whether it reads as the person saving. Saved through
  `MishkaAutomation.EvalSuite :configure` (`:master_configure` for a master), as the person on the
  page.

  The page opens it with the suite's `suite_id`, `site_id` and settings in its `defaults`; the
  answer is the suite, its `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Page.EvalSettingsForm

  mishka_gervaz do
    form do
      identity do
        name :knowledge_eval_settings
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :settings do
          fields [:name, :proves, :bar, :stops, :runs_on, :after_changes, :read_as_me]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :name, :text do
          required true
          max_length 80

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        field :proves, :text do
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "What it proves") end
          end
        end

        field :bar, :select do
          options &EvalSettingsForm.bar_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "It passes when") end
          end
        end

        field :stops, :select do
          options &EvalSettingsForm.stops_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "A failure stops") end
          end
        end

        field :runs_on, :select do
          options &EvalSettingsForm.runs_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "It runs") end
          end
        end

        field :after_changes, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Run again after this many new notes") end
          end
        end

        field :read_as_me, :toggle do
          default false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Read as me") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Its runs find only what this person may find. Turn it on to read as you from now on."
              )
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
      accept [
        :suite_id,
        :site_id,
        :name,
        :proves,
        :bar,
        :stops,
        :runs_on,
        :after_changes,
        :read_as_me
      ]

      manual EvalSettingsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 80]

    attribute :proves, :string, public?: true, constraints: [max_length: 200]
    attribute :bar, :integer, public?: true, default: 90, constraints: [min: 1, max: 100]

    attribute :stops, :atom,
      public?: true,
      default: :space,
      constraints: [one_of: [:nothing, :space]]

    attribute :runs_on, :atom,
      public?: true,
      default: :always,
      constraints: [one_of: [:always, :change, :hand]]

    attribute :after_changes, :integer,
      public?: true,
      default: 10,
      constraints: [min: 1, max: 10_000]

    attribute :read_as_me, :boolean, public?: true, default: false

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalSuite]
  end

  @doc "The bars a suite may set: 90, 95 or 100 percent of its cases."
  @spec bar_options() :: [{String.t(), String.t()}]
  def bar_options,
    do:
      for(
        bar <- [90, 95, 100],
        do: {dgettext("mishka_gervaz", "{$bar}% of its cases pass", bar: bar), to_string(bar)}
      )

  @doc "What a failure of Knowledge's suite may stop."
  @spec stops_options() :: [{String.t(), String.t()}]
  def stops_options,
    do: [
      {dgettext("mishka_gervaz", "A new model going live"), "space"},
      {dgettext("mishka_gervaz", "Nothing, it warns"), "nothing"}
    ]

  @doc "When a suite runs by itself."
  @spec runs_options() :: [{String.t(), String.t()}]
  def runs_options,
    do: [
      {dgettext("mishka_gervaz", "On every change and each night"), "always"},
      {dgettext("mishka_gervaz", "On every change"), "change"},
      {dgettext("mishka_gervaz", "Only by hand, and before a new model goes live"), "hand"}
    ]
end

defmodule MishkaAutomation.Knowledge.Page.EvalSettingsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.EvalSettingsForm` through
  `MishkaAutomation.EvalSuite :configure` (`:master_configure` for a master), as the person on
  the page.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.EvalSuite

  @fields ~w(name proves bar stops runs_on after_changes read_as_me)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    master? = is_nil(actor.site_id)
    site_id = Changeset.get_attribute(changeset, :site_id) || actor.site_id
    input = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    tenant = if(master?, do: nil, else: site_id)

    with {:ok, suite} <-
           Ash.get(EvalSuite, Changeset.get_attribute(changeset, :suite_id),
             actor: actor,
             tenant: site_id
           ),
         {:ok, kept} <-
           suite
           |> Ash.Resource.put_metadata(:tenant, tenant)
           |> Changeset.for_update((master? && :master_configure) || :configure, input,
             actor: actor,
             tenant: tenant
           )
           |> Ash.update() do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         suite_id: suite.id,
         site_id: site_id,
         kept: kept
       })}
    end
  end
end
