# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.StandInForm do
  @moduledoc """
  The small windows of the Settings page (#31) and the Plugin page that set what a plugin still to
  come will read (`MishkaAutomation.Settings.StandIns`): what a role may do, which CMS roles hold
  one of Automation's permissions, one plugin's own settings. One gervaz form over a resource with
  no table: its field draws the keys the window hands it in `defaults` (`keys`) as the design
  draws a settings form (`MishkaAutomationWeb.FieldTypes.SettingFields`, with `label`, `required`
  and `columns` from `defaults` too), and its hidden `setting` names what is saved:

  | `setting` | Saves |
  |---|---|
  | `role:<role>` | `MishkaAutomation.Settings.StandIns.save_role/4`, a checkbox per ability |
  | `permission:<id>` | `MishkaAutomation.Settings.StandIns.save_permission/4`, a checkbox per CMS role |
  | `plugin:<id>` | `MishkaAutomation.Settings.StandIns.save_plugin_settings/4`, the plugin's keys |
  | `provider:<id>` | `MishkaAutomation.Settings.StandIns.save_provider_limits/4`, the provider's limits |

  It saves for the actor's site, or every site's for a master on All sites; a refused value says
  why in one sentence under the field, and nothing is saved.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :stand_in
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :setting, :hidden

        field :values, MishkaAutomationWeb.FieldTypes.SettingFields do
          live_errors true
          options fn state -> state.defaults[:keys] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Choose") end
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
      accept [:setting, :values]
      manual MishkaAutomation.Settings.StandInForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :setting, :string, public?: true
    attribute :values, :map, public?: true
  end
end

defmodule MishkaAutomation.Settings.StandInForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.StandInForm` by its `setting` for the actor's site. A checkbox
  left off is not posted, so the chosen ones are the keys posted as on.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.StandIns

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    setting = Ash.Changeset.get_attribute(changeset, :setting) || ""
    values = Ash.Changeset.get_attribute(changeset, :values) || %{}

    case save(actor, setting, values) do
      {:ok, _saved} ->
        {:ok,
         struct(changeset.resource, %{
           id: Ash.UUID.generate(),
           setting: setting,
           values: values
         })}

      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :values, message: sentence)}

      {:error, _refused} ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp save(actor, "role:" <> role, values),
    do: StandIns.save_role(actor, actor.site_id, role, chosen(values))

  defp save(actor, "permission:" <> id, values),
    do: StandIns.save_permission(actor, actor.site_id, id, chosen(values))

  defp save(actor, "plugin:" <> id, values),
    do: StandIns.save_plugin_settings(actor, actor.site_id, id, values)

  defp save(actor, "provider:" <> id, values),
    do: StandIns.save_provider_limits(actor, actor.site_id, id, values)

  defp save(_actor, _setting, _values), do: {:error, :refused}

  defp chosen(values), do: for({name, on} <- values, on in [true, "true", "on"], do: name)
end
