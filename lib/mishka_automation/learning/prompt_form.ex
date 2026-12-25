# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.PromptForm do
  @moduledoc """
  "Make it part of the prompt" on Checks and learning (#339) as mishka_gervaz declares it: the
  instructions of a step with a lesson in them, to change before they are saved. The page opens it with
  what `MishkaAutomation.Learning.Rewrite.offer/2` answers; saving writes the draft of the workflow as the
  person (`MishkaAutomation.Learning.Rewrite.save/3`), and the saved record carries it in `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :checks_prompt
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
        field :stamp, :hidden

        field :instructions, :textarea do
          required true
          max_length 20_000

          ui do
            label fn -> dgettext("mishka_gervaz", "Instructions") end
            rows 10

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The step's standing words, sent first and as written in every run. The lesson is the last line: say it in your own words if you like."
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
      description "Writes the instructions into the step of the workflow's draft through `Workflow :save_draft`, as the person."
      accept [:workflow_id, :step_id, :stamp, :instructions]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true, allow_nil?: false
    attribute :step_id, :string, public?: true, allow_nil?: false
    attribute :stamp, :integer, public?: true, allow_nil?: false

    attribute :instructions, :string,
      public?: true,
      allow_nil?: false,
      constraints: [max_length: MishkaAutomation.Learning.Rewrite.most()]

    attribute :kept, :term, public?: true
  end
end

defmodule MishkaAutomation.Learning.PromptForm.Save do
  @moduledoc "Saves `MishkaAutomation.Learning.PromptForm`, see `MishkaAutomation.Learning.Rewrite.save/3`."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Learning.Rewrite

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    of = Map.new([:workflow_id, :step_id, :stamp], &{&1, Changeset.get_attribute(changeset, &1)})

    case Rewrite.save(of, Changeset.get_attribute(changeset, :instructions), actor) do
      {:ok, workflow} ->
        {:ok, struct(changeset.resource, Map.merge(of, %{id: workflow.id, kept: workflow}))}

      {:error, sentence} ->
        {:error, InvalidAttribute.exception(field: :instructions, message: sentence)}
    end
  end
end
