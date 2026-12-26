# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.CompareVersions do
  @moduledoc """
  "Compare two versions" in the builder's Versions tab (#33): pick an older and a newer published
  version of the workflow and see what changed between them, read-only: each step, group, start and
  pipe that was added, removed or changed, a changed one with its fields on both versions
  (`MishkaAutomation.Builder.WhatChanged`), as "Compare with live" on the workflow's page.

  Nothing is written. The create reads the two versions as the person (`Compare`), so a person
  who may not read the workflow's versions reads nothing, and both must be versions of the
  workflow in `workflow_id`. The choices are the tab's (`versions` in the form's `defaults`,
  `{"v3 · what changed", id}`), searched by their words, so a long history stays easy to pick
  from.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :compare_versions
      end

      source do
        actions do
          create :compare
          read :read
        end

        access :update, false
      end

      groups do
        group :pick do
          fields [:older, :newer, :workflow_id]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :workflow_id, :hidden

        field :older, :select do
          mode :search
          options &Edits.choices(&1, :versions)

          ui do
            label fn -> dgettext("mishka_gervaz", "From") end
            placeholder fn -> dgettext("mishka_gervaz", "An older version") end
            empty_text fn -> dgettext("mishka_gervaz", "No version yet") end
            no_match_text fn -> dgettext("mishka_gervaz", "No version matches") end
          end
        end

        field :newer, :select do
          mode :search
          options &Edits.choices(&1, :versions)

          ui do
            label fn -> dgettext("mishka_gervaz", "To") end
            placeholder fn -> dgettext("mishka_gervaz", "A newer version") end
            empty_text fn -> dgettext("mishka_gervaz", "No version yet") end
            no_match_text fn -> dgettext("mishka_gervaz", "No version matches") end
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

    create :compare do
      accept [:workflow_id, :older, :newer]
      manual MishkaAutomation.Builder.CompareVersions.Compare

      validate present([:workflow_id, :older, :newer]),
        message: dgettext_noop("mishka_gervaz", "Choose two versions.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :older, :uuid, public?: true
    attribute :newer, :uuid, public?: true
    attribute :older_number, :integer, public?: true
    attribute :newer_number, :integer, public?: true
    attribute :changes, {:array, :map}, public?: true, default: []
  end
end

defmodule MishkaAutomation.Builder.CompareVersions.Compare do
  @moduledoc """
  The manual create of `MishkaAutomation.Builder.CompareVersions`: the workflow and its two chosen
  versions read as the actor, in one query for the versions, and what changed from the first to
  the second. Nothing is written.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Builder.{Publishing, WhatChanged}
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Version
  alias MishkaAutomation.Workflow.Definition

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :workflow_id)
    older = Changeset.get_attribute(changeset, :older)
    newer = Changeset.get_attribute(changeset, :newer)

    with {:ok, workflow} <- Publishing.workflow(id, actor),
         {:ok, %{^older => from, ^newer => to}} <- versions(workflow, [older, newer], actor) do
      {:ok,
       struct(changeset.resource,
         id: Ash.UUID.generate(),
         workflow_id: id,
         older: older,
         newer: newer,
         older_number: from.number,
         newer_number: to.number,
         changes:
           from.definition
           |> Definition.today()
           |> VersionChanges.apart(Definition.today(to.definition))
           |> WhatChanged.told(%{actor: actor, site_id: workflow.site_id})
       )}
    else
      {:error, message} when is_binary(message) -> refused(message)
      _missing -> refused(gettext("Choose two versions of this workflow."))
    end
  end

  defp refused(message),
    do: {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :newer, message: message)}

  defp versions(workflow, ids, actor) do
    Version
    |> Ash.Query.for_read(:for_workflow, %{workflow_id: workflow.id})
    |> Ash.Query.filter(id in ^Enum.uniq(ids))
    |> Ash.Query.select([:id, :number, :definition])
    |> Ash.read(actor: actor, tenant: workflow.site_id)
    |> case do
      {:ok, found} -> {:ok, Map.new(found, &{&1.id, &1})}
      {:error, _refused} -> :error
    end
  end
end
