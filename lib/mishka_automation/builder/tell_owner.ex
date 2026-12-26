# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TellOwner do
  @moduledoc """
  "Tell the owner" in the builder's Workflow tab (#33): how the workflow's owner hears that a run
  failed or is held (`MishkaAutomation.Resources.Notifiers.TellOwner`), the same choice and the
  same save as One workflow's Settings tab (`MishkaAutomation.Workflow.Page.SettingsForm`). It is
  the workflow's own setting, not the draft's, so it holds at once, with no publish: its manual
  create runs the workflow's `:update_settings` as the actor (`:master_update_settings` for a
  master) with `tell_owner` only. Who may change it is who may change the workflow's settings:
  its project's publisher; anyone else is refused in a sentence.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Workflow.Page.SettingsForm

  mishka_gervaz do
    form do
      identity do
        name :tell_owner
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :tell_owner, :select do
          options &SettingsForm.tell_owner_choices/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell the owner") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "About failures and held runs. It holds at once, with no publish."
              )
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

    create :keep do
      accept [:workflow_id, :tell_owner]
      manual MishkaAutomation.Builder.TellOwner.Write

      validate present([:workflow_id, :tell_owner]),
        message: dgettext_noop("mishka_gervaz", "Choose how the owner hears.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :tell_owner, :atom, public?: true, constraints: [one_of: [:admin, :email, :chat]]
    attribute :said, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.TellOwner.Write do
  @moduledoc "The manual create of `MishkaAutomation.Builder.TellOwner`: `:update_settings` as the actor, `:master_update_settings` for a master."
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Workflow

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :workflow_id)
    tell = Changeset.get_attribute(changeset, :tell_owner)

    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         {:ok, saved} <-
           MishkaAutomation.Scope.update(workflow, :update_settings, %{tell_owner: tell}, actor) do
      {:ok,
       struct(changeset.resource,
         id: Ash.UUID.generate(),
         workflow_id: id,
         tell_owner: saved.tell_owner,
         said: said(saved.tell_owner)
       )}
    end
  end

  defp said(:email),
    do: gettext("Its owner now hears of failures and held runs in the admin and by email.")

  defp said(:chat),
    do: gettext("Its owner now hears of failures and held runs in the admin and in their chat.")

  defp said(_admin), do: gettext("Its owner now hears of failures and held runs in the admin.")
end
