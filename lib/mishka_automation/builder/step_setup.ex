# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepSetup do
  @moduledoc """
  The Setup of a step (#33, "What it does"): its step type's own settings, one row per field of
  the type's guarded_struct (`MishkaCmsCoreWeb.Forms.GuardedKeys`) or the keys the type names
  itself (`setup_keys/1`), saved as you type (`MishkaAutomation.Builder.Typed`). The form is
  opened with `settings_module`, `step_type` and the step's `settings` in its defaults, and `path` when the settings sit elsewhere in the node's data (the
  trigger's, `["trigger", "settings"]`). Under a CMS event trigger's settings a note names the
  fields the picked event hands the run (`MishkaAutomation.Triggers.TriggerForm.event_fields/1`); under a step type's that
  has one, its note (`setup_note/0` of `MishkaAutomation.StepType`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Triggers.TriggerForm

  mishka_gervaz do
    form do
      identity do
        name :step_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :settings, :key_map do
          live_errors true
          options fn state -> Typed.setup_keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it does") end
          end
        end
      end

      layout do
        notice :answers do
          position :before_submit
          type :info
          content &TriggerForm.answers_note/1
          show_when &TriggerForm.answers?/1
        end

        notice :event_fields do
          position :before_submit
          type :neutral
          content &TriggerForm.event_fields/1
          show_when &TriggerForm.event_fields?/1
        end

        notice :step_note do
          position :before_submit
          type :neutral
          content &Typed.setup_note/1
          show_when &Typed.setup_note?/1
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:settings]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :settings, :map, public?: true
  end
end
