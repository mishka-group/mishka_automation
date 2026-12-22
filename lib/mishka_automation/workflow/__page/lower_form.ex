# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.LowerForm do
  @moduledoc """
  "Lower the level of …" (#56, the Trust tab) as mishka_gervaz declares it: the new level, one of
  those below the workflow's, and why. It holds nothing of its own: `:lower` lowers the workflow
  through its `:lower_level`, as the person, at once.

  The page opens it with `defaults`: `workflow_id`, `level` (one below the current) and `levels`
  (the choices), `MishkaAutomationWeb.Workflow.Parts.lower_defaults/1`. The builder's Level
  drawer adds `notify: {module, id}`, and its `after_save` (`MishkaAutomation.Builder.Edits.saved/2`)
  hands the lowered record there; the Trust tab hears the form's `{:form_saved, ...}` instead.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :lower_level
      end

      source do
        actions do
          create :lower
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :level, :segmented do
          required true
          options fn state -> state.defaults[:levels] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "New level") end
          end
        end

        field :reason, :text do
          required true
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "A check started to fail") end
          end
        end
      end

      hooks do
        before_save &MishkaAutomation.Builder.Edits.held/2
        after_save &MishkaAutomation.Builder.Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :lower do
      accept [:workflow_id, :level, :reason]

      validate present(:level), message: dgettext_noop("mishka_gervaz", "Choose the new level.")

      validate present(:reason),
        message: dgettext_noop("mishka_gervaz", "Please say why, in a few words.")

      manual __MODULE__.Lower
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :level, :integer, public?: true, constraints: [min: 1, max: 4]
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end

  defmodule Lower do
    @moduledoc "Lowers the workflow (`MishkaAutomation.Workflow`'s `:lower_level`, `:master_lower_level` for a master) as the person."
    use Ash.Resource.ManualCreate

    @impl true
    def create(changeset, _opts, context) do
      id = Ash.Changeset.get_attribute(changeset, :workflow_id)
      level = Ash.Changeset.get_attribute(changeset, :level)
      reason = Ash.Changeset.get_attribute(changeset, :reason)

      with {:ok, workflow} <-
             Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: context.actor),
           {:ok, lowered} <-
             MishkaAutomation.Scope.update(
               workflow,
               :lower_level,
               %{level: level, reason: reason},
               context.actor
             ) do
        {:ok,
         struct(changeset.resource, %{
           id: Ash.UUID.generate(),
           workflow_id: id,
           level: lowered.level
         })}
      end
    end
  end
end
