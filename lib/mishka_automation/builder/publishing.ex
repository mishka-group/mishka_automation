# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Publishing do
  @moduledoc """
  The manual creates of the builder's Publish form and Roll back form
  (`MishkaAutomation.Builder.Publish`, `MishkaAutomation.Builder.RollBack`): each reads the
  workflow as the actor and runs its own action, so every policy and rule stays the workflow's:
  Publish is `:go_live`, refused while the draft's to-do list has an open item
  (`MishkaAutomation.Workflow.ToDo`), as on its page; Roll back is `:restore`. The record it gives
  back names the version that is now live.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow

  @impl true
  def create(changeset, opts, %{actor: actor}) do
    args = Map.merge(changeset.attributes, changeset.arguments)

    with {:ok, workflow} <-
           Ash.get(Workflow, args.workflow_id, action: :read_any, actor: actor),
         {:ok, done} <- run(opts[:action], workflow, args, actor: actor, tenant: workflow.site_id),
         {:ok, done} <- Ash.load(done, [:live_version], actor: actor, tenant: workflow.site_id) do
      number = done.live_version && done.live_version.number

      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         workflow_id: done.id,
         number: number,
         draft: done.draft,
         said: said(opts[:action], number)
       })}
    end
  end

  defp run(:publish, workflow, args, opts),
    do: MishkaAutomation.go_live(workflow, %{note: args[:note]}, opts)

  defp run(:restore, workflow, args, opts),
    do: MishkaAutomation.restore_workflow(workflow, args.version_id, %{note: args[:reason]}, opts)

  defp said(:publish, number), do: gettext("v%{n} is live. New runs use it.", n: number)

  defp said(:restore, number),
    do: gettext("Rolled back: it is live again as v%{n}.", n: number)
end

defmodule MishkaAutomation.Builder.Publish do
  @moduledoc """
  "Publish v{n}" (#33): what changed, at most 160 characters, then the draft becomes the next
  version, which new runs use at once (`MishkaAutomation.Workflow`'s `:go_live`, once its to-do
  list is done).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{Edits, Publishing}

  mishka_gervaz do
    form do
      identity do
        name :publish_workflow
      end

      source do
        actions do
          create :publish
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :note, :textarea do
          required true
          max_length 160

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "What changed") end
            placeholder fn -> dgettext("mishka_gervaz", "Adds the fix loop after the checks") end
            description fn -> dgettext("mishka_gervaz", "Shown in the list of versions.") end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :publish do
      accept [:workflow_id, :note]
      manual {Publishing, action: :publish}

      validate present(:note), message: dgettext_noop("mishka_gervaz", "Say what changed.")

      validate string_length(:note, max: 160),
        message: dgettext_noop("mishka_gervaz", "At most 160 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :note, :string, public?: true
    attribute :number, :integer, public?: true
    attribute :draft, :map, public?: true
    attribute :said, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.RollBack do
  @moduledoc """
  "Roll back to {v}?" (#33): why, then the old version is published again as a new version and
  becomes the draft (`MishkaAutomation.Workflow`'s `:restore`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{Edits, Publishing}

  mishka_gervaz do
    form do
      identity do
        name :roll_back
      end

      source do
        actions do
          create :roll_back
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden
        field :version_id, :hidden

        field :reason, :text do
          required true
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The new prompt made drafts too short")
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :roll_back do
      accept [:workflow_id, :version_id, :reason]
      manual {Publishing, action: :restore}

      validate present([:version_id, :reason]),
        message: dgettext_noop("mishka_gervaz", "Say why you roll back.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :version_id, :uuid, public?: true
    attribute :reason, :string, public?: true
    attribute :number, :integer, public?: true
    attribute :draft, :map, public?: true
    attribute :said, :string, public?: true
  end
end
