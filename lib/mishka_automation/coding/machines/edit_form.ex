# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.EditForm do
  @moduledoc """
  What a person changes of a machine on its page (#71), saved through
  `MishkaAutomation.CodingMachine`'s `:edit` as them. One form drawn in three places, by the
  `part` the page puts in its defaults: `"name"` ("Rename this machine"), `"limits"` ("Limits of
  …") and `"all"` (the Settings tab). Only the fields of its part are drawn and saved.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Machines.EditForm.Save
  alias MishkaAutomationWeb.Coding.MachineChoices, as: Choices
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :coding_machine
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :machine do
          fields [
            :opened,
            :machine_id,
            :part,
            :most,
            :name,
            :owner_id,
            :at_once,
            :hours,
            :wait_hours,
            :when_off,
            :project_ids
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :machine_id, :hidden
        field :part, :hidden

        field :most, :hidden do
          virtual true
        end

        field :name, :text do
          required true
          max_length 40
          visible &Choices.named?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end

            description fn ->
              dgettext("mishka_gervaz", "Shown on steps, tasks and in the activity log.")
            end
          end
        end

        field :owner_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &Pickers.coders/2
          visible &Choices.whole?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Owner") end
            placeholder fn -> dgettext("mishka_gervaz", "Nobody: a shared machine") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody who may use the coding agents of this site matches"
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only this person's agent can pair it. They may unpair it and see its tasks first."
              )
            end
          end
        end

        field :at_once, :number do
          required true
          visible &Choices.limited?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tasks at once") end
            description &Choices.most_text/1
          end
        end

        field :hours, :select do
          options &Choices.hours/0
          visible &Choices.limited?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When it may work") end

            description fn ->
              dgettext("mishka_gervaz", "Outside these hours its steps wait.")
            end
          end
        end

        field :wait_hours, :number do
          required true
          visible &Choices.limited?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When it is off, a step waits (hours)") end
            description fn -> dgettext("mishka_gervaz", "0 means it does not wait at all.") end
          end
        end

        field :when_off, :select do
          options &Choices.after_wait/0
          visible &Choices.limited?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Then") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What an AI step does after the wait. A Coding agent step ends as late: no model does its work."
              )
            end
          end
        end

        field :project_ids, :relation do
          resource MishkaAutomation.Project
          display_field &Pickers.project_label/2
          search_field :name
          mode :search_multi
          load_action :pick
          load &Pickers.site_projects/2
          visible &Choices.whole?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Projects that may send it work") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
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
        :opened,
        :machine_id,
        :part,
        :name,
        :owner_id,
        :at_once,
        :hours,
        :wait_hours,
        :when_off,
        :project_ids
      ]

      manual Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :machine_id, :uuid, allow_nil?: false, public?: true

    attribute :part, :atom,
      default: :all,
      public?: true,
      constraints: [one_of: [:name, :limits, :all]]

    attribute :name, :string, public?: true, constraints: [max_length: 40]
    attribute :owner_id, :uuid, public?: true
    attribute :at_once, :integer, public?: true
    attribute :hours, :atom, public?: true, constraints: [one_of: [:any, :day, :night]]
    attribute :wait_hours, :integer, public?: true, constraints: [min: 0, max: 72]
    attribute :when_off, :atom, public?: true, constraints: [one_of: [:api, :stop]]
    attribute :project_ids, {:array, :uuid}, public?: true
    attribute :machine, :struct, constraints: [instance_of: MishkaAutomation.CodingMachine]
  end
end

defmodule MishkaAutomation.Coding.Machines.EditForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Machines.EditForm`: reads the machine as the person on the page and
  runs `:edit` with the fields of the form's part.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.{CodingMachine, Meanwhile}

  @limits [:at_once, :hours, :wait_hours, :when_off]
  @parts %{
    name: [:name],
    limits: @limits,
    all: [:name, :owner_id, :project_ids | @limits]
  }

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)
    typed = Map.take(form, Map.fetch!(@parts, form.part))

    with {:ok, machine} <- CodingMachine.of(form.machine_id, actor),
         {:ok, params} <- Meanwhile.mine(form.opened, typed, Map.take(machine, Map.keys(typed))),
         {:ok, machine} <- CodingMachine.change(machine, :edit, params, actor),
         do: {:ok, %{form | machine: machine}}
  end
end
