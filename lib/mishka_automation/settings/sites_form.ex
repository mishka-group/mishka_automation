# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SitesForm do
  @moduledoc """
  A master-only list of sites on Automation's Settings page (ADR 0019), picked by name from a
  search over the active sites, one page at a time (`MishkaAutomationWeb.Pickers.sites/2`), never
  typed as ids. Its `list` names the setting:

    * `"script:<language>"`: the sites that may write workflow code in a script language that is
      not on by default (`MishkaAutomation.ScriptLanguages.sites_key/1`, #127), on the Script
      languages part;
    * `"memory"`: the sites that may run workflows in memory (`MishkaAutomation.Memory.sites_key/0`,
      #142), on the Memory runs part;
    * `"hub_open"`: the sites closed to MCPs without sign-in
      (`MishkaAutomation.Hub.Open.closed_key/0`, #188 stage 7, ADR 0032), on the MCPs without
      sign-in part, with a `reason`, which only this list shows and which is needed when a site
      is taken off (it may have them again).

  The form is opened with `list` and `site_ids` (the sites named now) in its `defaults`. Saving
  keeps the list for every site as the actor, so only a master may save it, and keeps the change
  as a line of the activity log (`MishkaAutomation.Settings.SitesForm.Save`); an empty list names
  no site.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :sites
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :list, :hidden

        field :reason, :text do
          visible fn state -> state.field_values[:list] == "hub_open" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Why a site may have MCPs anyone can call again")
            end
          end
        end

        field :site_ids, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search_multi
          load &MishkaAutomationWeb.Pickers.sites/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Sites") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the sites by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The master behind `actor`, as the master of every site, or nil for anyone else. A master with a
  site picked in the top bar is handed to a page as that site's admin
  (`MishkaCmsCore.Accounts.AdminSite.acting/2`); the list is still one for every site, so the form
  is drawn and saved as the master.
  """
  @spec master(map() | nil) :: map() | nil
  def master(actor) do
    case MishkaCmsCore.Accounts.AdminSite.master?(actor) do
      true -> %{actor | site_id: nil}
      false -> nil
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:list, :site_ids, :reason]
      manual MishkaAutomation.Settings.SitesForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :list, :string, public?: true
    attribute :site_ids, {:array, :uuid}, public?: true, default: []
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end
end

defmodule MishkaAutomation.Settings.SitesForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.SitesForm`: the list it names, for every site, as a master,
  through the action that keeps the change as a line of the activity log: the memory list through
  `MishkaAutomation.control_memory_sites/2` (a `MishkaAutomation.MemoryAction` row), a script
  language's through `MishkaAutomation.change_script_sites/3` (a
  `MishkaAutomation.ScriptSitesChange` row), the open MCPs' through
  `MishkaAutomation.close_hub_sites/3` (a `MishkaAutomation.ToolChange` row, refused with no why
  when a site is taken off). Anyone else, a list it does not know, or a script
  language that is on by default or not installed, is refused and nothing is saved.
  """
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, %{actor: %{site_id: nil} = actor}) do
    list = Ash.Changeset.get_attribute(changeset, :list)
    ids = changeset |> Ash.Changeset.get_attribute(:site_ids) |> List.wrap() |> Enum.uniq()

    reason = Ash.Changeset.get_attribute(changeset, :reason)

    case saved(list, ids, reason, actor) do
      {:ok, _line} ->
        {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), list: list, site_ids: ids})}

      # The open MCPs' refusal says why (no why given); the others stay a plain Forbidden.
      {:error, %Ash.Error.Invalid{} = invalid} when list == "hub_open" ->
        {:error, invalid}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp saved("memory", ids, _reason, actor),
    do: MishkaAutomation.control_memory_sites(ids, actor: actor)

  defp saved("script:" <> key, ids, _reason, actor),
    do: MishkaAutomation.change_script_sites(key, ids, actor: actor)

  defp saved("hub_open", ids, reason, actor),
    do: MishkaAutomation.close_hub_sites(ids, reason, actor: actor)

  defp saved(_list, _ids, _reason, _actor), do: :error
end
