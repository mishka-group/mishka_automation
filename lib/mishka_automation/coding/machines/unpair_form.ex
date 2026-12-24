# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.UnpairForm do
  @moduledoc """
  "Unpair a machine" (#71): why, and for a machine whose agent signs in with a key of the hub,
  whether that key goes on for its other uses. Saved through `MishkaAutomation.CodingMachine`'s
  `:unpair` as the person on the page. From the page's defaults, `keyed` says whether there is such
  a key, `ends` what stops when it ends and `goes_on` what does not when it is kept: the form says the
  one that fits the switch.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Machines.UnpairForm.Save
  alias MishkaAutomationWeb.Coding.MachineChoices, as: Choices

  mishka_gervaz do
    form do
      identity do
        name :coding_unpair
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
          fields [:machine_id, :keyed, :why, :keep_key]
        end
      end

      layout do
        notice :ends do
          position {:before_group, :machine}
          type :error
          show_when &(not Choices.kept?(&1))
          content fn state -> state.defaults[:ends] end
        end

        notice :goes_on do
          position {:before_group, :machine}
          type :info
          show_when &Choices.kept?/1
          content fn state -> state.defaults[:goes_on] end
        end
      end

      fields do
        field :machine_id, :hidden

        field :keyed, :hidden do
          virtual true
        end

        field :why, :text do
          required true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "The laptop was replaced") end
          end
        end

        field :keep_key, :toggle do
          default false
          visible &Choices.keyed?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Keep the key, only take the machine off") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The key goes on for everything else. Leave this off when the machine was lost."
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
      accept [:machine_id, :why, :keep_key]
      manual Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :machine_id, :uuid, allow_nil?: false, public?: true
    attribute :why, :string, allow_nil?: false, public?: true, constraints: [max_length: 300]
    attribute :keep_key, :boolean, allow_nil?: false, default: false, public?: true
    attribute :machine, :struct, constraints: [instance_of: MishkaAutomation.CodingMachine]
  end
end

defmodule MishkaAutomation.Coding.Machines.UnpairForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Machines.UnpairForm`: reads the machine as the person on the page
  and runs `:unpair` as them, whose policies decide.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.CodingMachine

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)

    with {:ok, machine} <- CodingMachine.of(form.machine_id, actor),
         {:ok, machine} <-
           CodingMachine.change(machine, :unpair, Map.take(form, [:why, :keep_key]), actor),
         do: {:ok, %{form | machine: machine}}
  end
end
