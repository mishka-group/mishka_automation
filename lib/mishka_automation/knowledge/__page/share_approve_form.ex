# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.ShareApproveForm do
  @moduledoc """
  `Share "<note>"` on Knowledge (#235, board Knowledge, "Approve"): how far it reaches, any place
  up to the one asked and never wider, the one asked chosen
  (`MishkaAutomation.Knowledge.ShareForms.approve_options/2`), when to look at it again (never,
  in 90 days, in a year) and a note for the log. Saving answers the request's card as approved
  (`MishkaAutomation.Knowledge.ShareForms.answer/3`), as Decisions does.

  The page opens it with the request's `request_id`, the place asked as `to_scope` and its places
  as `share_options` in its `defaults`; the answer is the request, its `request`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.ShareForms

  mishka_gervaz do
    form do
      identity do
        name :knowledge_share_approve
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :approve do
          fields [:to_scope, :again, :why]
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

        field :again, :select do
          default "90"
          options &ShareForms.look_again_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Look at it again") end

            description fn ->
              dgettext("mishka_gervaz", "Shared memory ages. On that day it shows here again.")
            end
          end
        end

        field :why, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "A note for the log") end
            placeholder fn -> dgettext("mishka_gervaz", "True for every Content workflow") end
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
      accept [:request_id, :to_scope, :again, :why]

      argument :share_options, :term,
        description:
          "The places the window offers, read once as it opened (`defaults`); the save reads none of it."

      manual MishkaAutomation.Knowledge.Page.ShareApproveForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :request_id, :uuid, allow_nil?: false, public?: true
    attribute :to_scope, :string, allow_nil?: false, public?: true
    attribute :again, :string, public?: true, default: "90", constraints: [max_length: 10]
    attribute :why, :string, public?: true, constraints: [max_length: 120]

    attribute :request, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeShareRequest]
  end
end

defmodule MishkaAutomation.Knowledge.Page.ShareApproveForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.ShareApproveForm`: reads the request as the person on
  the page and answers its card approved with the place, the look-again choice and the note, as
  them; a refusal (a place wider than asked, a request decided meanwhile) is drawn on the form.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Decisions.CardForm
  alias MishkaAutomation.Knowledge.Page.ShareApproveForm
  alias MishkaAutomation.Knowledge.ShareForms
  alias MishkaAutomation.KnowledgeShareRequest

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :request_id)

    answer = %{
      "answer" => "approved",
      "to" => Changeset.get_attribute(changeset, :to_scope),
      "again" => Changeset.get_attribute(changeset, :again) || "90",
      "note" => Changeset.get_attribute(changeset, :why) || ""
    }

    with {:ok, request} <- Ash.get(KnowledgeShareRequest, id, actor: actor, tenant: actor.site_id),
         {:ok, decided} <- ShareForms.answer(request, answer, actor) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         request_id: id,
         to_scope: answer["to"],
         request: decided
       })}
    else
      {:error, error} -> {:error, CardForm.refused(error, ShareApproveForm)}
    end
  end
end
