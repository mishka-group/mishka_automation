# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.RenameWorkflow do
  @moduledoc """
  "Rename the workflow" (#33), opened from the builder's title: its name (at most 120 characters)
  and the sentence of what it does (at most 200). Unlike the other builder forms it writes at
  once: its manual create runs the workflow's `:update_settings` as the actor, with the name and
  the sentence only, so the Workflows list and every page read the new name, and the draft's
  `meta` follows (`MishkaAutomation.Resources.Changes.PutSettings`). Who may rename is who may
  change the workflow's settings: its project's publisher.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :rename_workflow
      end

      source do
        actions do
          create :rename
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        field :description, :textarea do
          max_length 200

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "What it does") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Checks the site every hour and tells a person")
            end
          end
        end
      end

      hooks do
        before_save &Edits.held/2
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :rename do
      accept [:workflow_id, :name, :description]
      manual MishkaAutomation.Builder.RenameWorkflow.Write

      validate present([:workflow_id, :name]),
        message: dgettext_noop("mishka_gervaz", "Write a name.")

      validate string_length(:name, max: 120),
        message: dgettext_noop("mishka_gervaz", "At most 120 characters.")

      validate string_length(:description, max: 200),
        message: dgettext_noop("mishka_gervaz", "At most 200 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :name, :string, public?: true
    attribute :description, :string, public?: true
    attribute :said, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.RenameWorkflow.Write do
  @moduledoc "The manual create of `MishkaAutomation.Builder.RenameWorkflow`: `:update_settings` as the actor, `:master_update_settings` for a master."
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Workflow

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :workflow_id)
    name = changeset |> Changeset.get_attribute(:name) |> String.trim()
    description = Changeset.get_attribute(changeset, :description)

    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         {:ok, renamed} <-
           MishkaAutomation.Scope.update(
             workflow,
             :update_settings,
             %{name: name, description: description},
             actor
           ) do
      {:ok,
       struct(changeset.resource,
         id: Ash.UUID.generate(),
         workflow_id: id,
         name: renamed.name,
         description: description,
         said: gettext("The workflow is called \"{$name}\" now.", name: renamed.name)
       )}
    end
  end
end
