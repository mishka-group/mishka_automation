# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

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
    attribute :stamp, :integer, public?: true
    attribute :saved_at, :utc_datetime_usec, public?: true
    attribute :said, :string, public?: true
  end
end
