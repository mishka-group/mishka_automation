# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.ShadowForm do
  @moduledoc """
  "Run it in shadow" on Checks and learning (#339) as mishka_gervaz declares it: for how many runs of the
  live version the draft's prompt answers beside it. Saving starts a `MishkaAutomation.PromptShadow` as the
  person, and the saved record carries it in `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :checks_shadow
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden
        field :step_id, :hidden

        field :wanted, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "For how many runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The next runs of the live version, 1 to 200. Under 10 nothing can be told from luck."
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
      description "Starts the shadow through `PromptShadow :start`, as the person."
      accept [:workflow_id, :step_id, :wanted]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true, allow_nil?: false
    attribute :step_id, :string, public?: true, allow_nil?: false

    attribute :wanted, :integer,
      public?: true,
      allow_nil?: false,
      default: 20,
      constraints: [min: 1, max: 200]

    attribute :kept, :term, public?: true
  end
end

defmodule MishkaAutomation.Learning.ShadowForm.Save do
  @moduledoc "Saves `MishkaAutomation.Learning.ShadowForm`: a refusal is said at its field."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Workflow.States

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    of = Map.new([:workflow_id, :step_id, :wanted], &{&1, Changeset.get_attribute(changeset, &1)})

    case MishkaAutomation.start_shadow(of.workflow_id, of.step_id, %{wanted: of.wanted},
           actor: actor,
           tenant: actor.site_id
         ) do
      {:ok, shadow} ->
        {:ok, struct(changeset.resource, Map.merge(of, %{id: shadow.id, kept: shadow}))}

      {:error, error} ->
        {:error, InvalidAttribute.exception(field: :wanted, message: States.message(error))}
    end
  end
end
