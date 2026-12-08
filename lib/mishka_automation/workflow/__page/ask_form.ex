# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.AskForm do
  @moduledoc """
  "Ask to raise … to level n" (#56, the Trust tab) as mishka_gervaz declares it: why it should get
  more freedom, and the person asked, one of those who may raise it. It holds nothing of its own:
  `:ask` asks through the workflow's `:ask_level`, as the person, which opens a level card on
  Decisions for the person asked (`MishkaAutomation.Resources.Changes.AskLevel`).

  The page opens it with `defaults`: `workflow_id`, `to_id` (the first person who may raise it)
  and `people` (the choices, "Alex Brandt · site owner"),
  `MishkaAutomationWeb.Workflow.Parts.ask_defaults/1`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :ask_level
      end

      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :reason, :textarea do
          required true
          max_length 500

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Why should it get more freedom?") end
            rows 3

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "It has run for a month without a wrong action, and the cards it asks are always approved."
              )
            end
          end
        end

        field :to_id, :select do
          required true
          options fn state -> state.defaults[:people] || [] end

          ui do
            span 2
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

    create :ask do
      accept [:workflow_id, :to_id, :reason]

      validate present(:reason),
        message: dgettext_noop("mishka_gervaz", "Please say why, in a few words.")

      validate present(:to_id),
        message: dgettext_noop("mishka_gervaz", "Choose the person to ask.")

      manual __MODULE__.Ask
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :to_id, :uuid, public?: true
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end

  defmodule Ask do
    @moduledoc "Asks to raise the workflow (`MishkaAutomation.Workflow`'s `:ask_level`, `:master_ask_level` for a master) as the person."
    use Ash.Resource.ManualCreate

    @impl true
    def create(changeset, _opts, context) do
      id = Ash.Changeset.get_attribute(changeset, :workflow_id)
      to_id = Ash.Changeset.get_attribute(changeset, :to_id)
      reason = Ash.Changeset.get_attribute(changeset, :reason)

      with {:ok, workflow} <-
             Ash.get(MishkaAutomation.Workflow, id, action: :read_any, actor: context.actor),
           {:ok, _asked} <-
             MishkaAutomation.Scope.update(
               workflow,
               :ask_level,
               %{to_id: to_id, reason: reason},
               context.actor
             ) do
        {:ok,
         struct(changeset.resource, %{id: Ash.UUID.generate(), workflow_id: id, to_id: to_id})}
      end
    end
  end
end
