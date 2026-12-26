# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.CapturePlaceForm do
  @moduledoc """
  "Where does it belong?" when the press alone does not say (#237): the person may add to more
  than one project memory, or picked This workflow and the capture names none. The memory, among
  the project memories they may add to, and for This workflow one workflow of its project, saved
  through `MishkaAutomation.Knowledge.Capture.place/4`.

  The page opens it with the capture's `capture_id` and the place pressed, `place` (`"project"`
  or `"workflow"`), in its `defaults`; the answer is the capture, `capture`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Capture, NoteForm}
  alias MishkaAutomation.Knowledge.Page.CapturePlaceForm
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :knowledge_capture_place
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :place do
          fields [:memory_id, :workflow_id]
        end
      end

      fields do
        field :memory_id, :choice_cards do
          required true
          options &CapturePlaceForm.memory_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Project memory") end
          end
        end

        field :workflow_id, :select do
          mode :search
          options &NoteForm.workflow_options/1
          visible &CapturePlaceForm.workflow?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Workflow") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a workflow") end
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
      accept [:capture_id, :place, :memory_id, :workflow_id]
      manual MishkaAutomation.Knowledge.Page.CapturePlaceForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :capture_id, :uuid, allow_nil?: false, public?: true

    attribute :place, :string,
      allow_nil?: false,
      public?: true,
      constraints: [match: ~r/\A(project|workflow)\z/]

    attribute :memory_id, :uuid, allow_nil?: false, public?: true
    attribute :workflow_id, :uuid, public?: true

    attribute :capture, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeCapture]
  end

  @doc "The project memories the person of `state` may add notes to, as choice cards. One read."
  @spec memory_options(map()) :: [keyword()]
  def memory_options(state) do
    state
    |> Map.get(:current_user)
    |> Capture.project_memories(Pickers.site_id(state))
    |> Enum.map(
      &[label: Pickers.memory_name(&1), value: &1.id, description: NoteForm.kind_text(&1.kind)]
    )
  end

  @doc "Whether the form `state` places the note in one workflow: the page's `defaults` say so."
  @spec workflow?(map()) :: boolean()
  def workflow?(%{defaults: %{place: "workflow"}}), do: true
  def workflow?(_state), do: false
end

defmodule MishkaAutomation.Knowledge.Page.CapturePlaceForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.CapturePlaceForm`: reads the capture as the person on
  the page and places its note where they picked (`MishkaAutomation.Knowledge.Capture.place/4`).
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.KnowledgeCapture

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    place = changeset |> Changeset.get_attribute(:place) |> String.to_existing_atom()

    picked = %{
      memory_id: Changeset.get_attribute(changeset, :memory_id),
      workflow_id: Changeset.get_attribute(changeset, :workflow_id)
    }

    with {:ok, capture} <-
           Ash.get(KnowledgeCapture, Changeset.get_attribute(changeset, :capture_id),
             actor: actor,
             tenant: actor.site_id
           ),
         {:ok, placed} <- placed(Capture.place(capture, place, actor, picked)) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         place: to_string(place),
         capture: placed
       })}
    end
  end

  defp placed({:ok, capture}), do: {:ok, capture}

  defp placed({:error, :choose}),
    do:
      {:error,
       Ash.Error.Changes.InvalidAttribute.exception(
         field: :workflow_id,
         message: gettext("Pick a workflow of the memory's project.")
       )}

  defp placed({:error, sentence}),
    do:
      {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :memory_id, message: sentence)}
end
