# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.ShareAskForm do
  @moduledoc """
  "Ask to share this note wider" on the page of one note (#235, board Note): where it should
  reach, only places wider than where it is (`MishkaAutomation.Knowledge.Share.targets/3`), why
  more runs should read it, and who decides, a searchable list of the site's people who may share
  notes (none picked: any of them). Saved through `MishkaAutomation.KnowledgeShareRequest :ask`
  (`:master_ask` for a master), as the person on the page.

  The page opens it with the note's `note_id`, `site_id` and its places as `share_options` in
  its `defaults`; the answer is the request, its `request`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.ShareForms

  mishka_gervaz do
    form do
      identity do
        name :knowledge_share_ask
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :ask do
          fields [:to_scope, :why, :decider_id]
        end
      end

      fields do
        field :to_scope, :choice_cards do
          required true
          options &ShareForms.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Share it with") end
          end
        end

        field :why, :textarea do
          required true
          max_length 500

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "Why should more runs read it?") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Every Content workflow needs the tenancy rule, not only this one."
              )
            end
          end
        end

        field :decider_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &ShareForms.deciders/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who decides") end
            placeholder fn -> dgettext("mishka_gervaz", "Anyone who may share notes") end
            empty_text fn -> dgettext("mishka_gervaz", "Nobody who may share notes matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only people who may share notes on this site are listed. Leave it empty and any of them decides."
              )
            end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:note_id, :site_id, :to_scope, :why, :decider_id]

      argument :share_options, :term,
        description:
          "The places the window offers, read once as it opened (`defaults`); the save reads none of it."

      manual MishkaAutomation.Knowledge.Page.ShareAskForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :to_scope, :string, allow_nil?: false, public?: true

    attribute :why, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 500]

    attribute :decider_id, :uuid, public?: true

    attribute :request, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeShareRequest]
  end
end

defmodule MishkaAutomation.Knowledge.Page.ShareAskForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.ShareAskForm`: asks through
  `MishkaAutomation.KnowledgeShareRequest :ask` (`:master_ask` with the note's site for a
  master) as the person on the page, whose refusal is drawn under its field.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.KnowledgeShareRequest

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    input = %{
      note_id: Changeset.get_attribute(changeset, :note_id),
      to_scope: Changeset.get_attribute(changeset, :to_scope),
      why: Changeset.get_attribute(changeset, :why),
      decider_id: Changeset.get_attribute(changeset, :decider_id)
    }

    site_id = Changeset.get_attribute(changeset, :site_id)

    {action, input, tenant} =
      case actor do
        %{site_id: nil} -> {:master_ask, Map.put(input, :site_id, site_id), nil}
        _site_user -> {:ask, input, actor.site_id}
      end

    with {:ok, request} <-
           KnowledgeShareRequest
           |> Changeset.for_create(action, input, actor: actor, tenant: tenant)
           |> Ash.create() do
      {:ok, struct(changeset.resource, Map.merge(input, %{id: request.id, request: request}))}
    end
  end
end
