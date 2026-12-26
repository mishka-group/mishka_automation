# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.HoldersForm do
  @moduledoc """
  "Who has ..." on Settings, "Who may use it" (#31), as mishka_gervaz declares it: the people of the site
  who hold one of the CMS permissions Automation is opened with, picked from a search over the site's
  people. It holds nothing of its own: a save gives and takes the permission as the person on the page
  (`MishkaAutomation.People.Holders.change/4`).

  The page opens it with `defaults`: `permission` (`"open"` or `"api"`), `user_ids` (who has it now and
  can lose it), `before` (the same ids in one text: only what differs from it is written, so somebody
  given it in another tab meanwhile keeps it), `site_id`, `locked` (the ids not offered, because they
  keep it) and `gives` (false: nobody new is offered, the reader does not hold it themselves). The record
  it answers says what changed (`done`), for Undo.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :permission_holders
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :permission, :hidden
        field :before, :hidden

        field :user_ids, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &Pickers.holders/2

          ui do
            label fn -> dgettext("mishka_gervaz", "People who have it") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people of this site by email") end
            empty_text fn -> dgettext("mishka_gervaz", "No other person of this site") end
            no_match_text fn -> dgettext("mishka_gervaz", "No person of this site matches.") end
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
      description "Gives a CMS permission that opens Automation to people of the site, and takes it from others."
      accept [:permission, :before, :user_ids]
      manual MishkaAutomation.People.HoldersForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :permission, :string, public?: true
    attribute :before, :string, public?: true
    attribute :user_ids, {:array, :uuid}, public?: true, default: []

    attribute :done, :map do
      description "What the save gave and took, for its Undo."
    end
  end
end

defmodule MishkaAutomation.People.HoldersForm.Save do
  @moduledoc "Saves `MishkaAutomation.People.HoldersForm`; a refusal is one sentence under the people."
  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.People.Holders

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    which = Changeset.get_attribute(changeset, :permission)
    now = List.wrap(Changeset.get_attribute(changeset, :user_ids))
    before = String.split(Changeset.get_attribute(changeset, :before) || "", ",", trim: true)

    with true <- Holders.known?(which),
         {:ok, done} <- Holders.change(which, now -- before, before -- now, actor) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         permission: which,
         user_ids: now,
         done: done
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :user_ids, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
