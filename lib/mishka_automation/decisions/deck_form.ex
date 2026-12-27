# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.DeckForm do
  @moduledoc """
  The master's picks above the deck of the Decisions page (#124), as mishka_gervaz declares them:
  two comboboxes that search as they are typed and read a page at a time.

    * Site (`MishkaAutomationWeb.Pickers.sites/2`), All sites first, only for a master looking at
      every site (`restricted`: a master handed the page as one site's admin has their site);
    * Workflow (`workflows/2`), All workflows first: the picked site's, every site's while none is
      picked, each named with its site on All sites and told from another of its name
      (`MishkaAutomationWeb.Pickers.workflow_label/2`). An archived one is offered only while the
      open tab shows a card of it.

  It is never saved. A pick is handed to the page as `{:deck_pick, field, id}` (`picked/2`, the
  form's `on_validate` hook, run in the page's process), the id `nil` for All; the page writes it
  into its address (`?site=&workflow=`). The page opens it with its picks in `defaults`, and the
  open tab, "Assigned to me" and "Urgent" there too (`tab`, `mine`, `urgent`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Wait
  alias MishkaAutomationWeb.Pickers

  @reads %{"waiting" => :deck_waiting, "answered" => :deck_answered, "expired" => :deck_expired}

  mishka_gervaz do
    form do
      identity do
        name :deck_picks
      end

      source do
        actions do
          create :choose
          read :read
        end

        access :update, false
      end

      fields do
        field :site_id, :relation do
          restricted true
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search
          load &Pickers.sites/2
          include_nil fn -> dgettext("mishka_gervaz", "All sites") end

          ui do
            label &SiteField.label/0
            placeholder fn -> dgettext("mishka_gervaz", "All sites") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end
          end
        end

        field :workflow_id, :relation do
          resource MishkaAutomation.Workflow
          display_field &Pickers.workflow_label/2
          search_field :name
          mode :search
          load_action :pick
          load &MishkaAutomation.Decisions.DeckForm.workflows/2
          include_nil fn -> dgettext("mishka_gervaz", "All workflows") end

          ui do
            label fn -> dgettext("mishka_gervaz", "Workflow") end
            placeholder fn -> dgettext("mishka_gervaz", "All workflows") end
            empty_text fn -> dgettext("mishka_gervaz", "No workflow matches") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Decisions.DeckForm.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :choose do
      description "The site and workflow picked; nothing is saved."
      accept [:site_id, :workflow_id]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :workflow_id, :uuid, public?: true
  end

  @doc """
  The workflows Workflow offers: `MishkaAutomationWeb.Pickers.workflows/2`, told apart, an archived
  one only when a card of it stands in the open tab, by the tab's own read. One query.
  """
  @spec workflows(Ash.Query.t(), map()) :: Ash.Query.t()
  def workflows(query, state) do
    cards = cards(state)

    query
    |> Pickers.workflows(state)
    |> Pickers.told_apart()
    |> Ash.Query.filter(
      state != :archived or
        exists(
          Wait,
          ^cards and
            (workflow_id == parent(id) or exists(run, workflow_id == parent(parent(id))))
        )
    )
  end

  # What the open tab's read keeps, without the picks, which the workflows are narrowed by already.
  defp cards(%{current_user: actor} = state) do
    given = Map.get(state, :defaults) || %{}
    action = Map.get(@reads, given[:tab], :deck_waiting)

    Wait
    |> Ash.Query.for_read(
      action,
      %{only_mine: given[:mine] == true, only_urgent: given[:urgent] == true},
      actor: actor
    )
    |> Map.fetch!(:filter)
    |> Map.fetch!(:expression)
  end

  @doc """
  The form's `on_validate` hook: a pick of the site or the workflow is sent to the page as
  `{:deck_pick, field, id}`, `field` `"site"` or `"workflow"` and `id` `nil` for All. The params
  stay as they are.
  """
  @spec picked(map(), map()) :: map()
  def picked(%{"_target" => ["form", field]} = params, _state)
      when field in ["site_id", "workflow_id"] do
    chosen =
      case get_in(params, ["form", field]) do
        id when is_binary(id) and id not in ["", "__nil__"] -> id
        _all -> nil
      end

    send(self(), {:deck_pick, String.trim_trailing(field, "_id"), chosen})
    params
  end

  def picked(params, _state), do: params
end
