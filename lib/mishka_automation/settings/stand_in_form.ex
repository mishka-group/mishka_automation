# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.StandInForm do
  @moduledoc """
  The small windows of the Settings page (#31) and the Plugin page: what a role may do (the
  table the project policies read, `MishkaAutomation.Settings.Roles`), and what a plugin still to
  come will read (`MishkaAutomation.Settings.StandIns`): one plugin's own settings, a provider's
  limits, its setup and a model added by its id. One gervaz form over a resource with
  no table: its field draws the keys the window hands it in `defaults` (`keys`) as the design
  draws a settings form (`MishkaAutomationWeb.FieldTypes.SettingFields`, with `label`, `required`
  and `columns` from `defaults` too), and its hidden `setting` names what is saved:

  | `setting` | Saves |
  |---|---|
  | `role:<role>` | `MishkaAutomation.Settings.Roles.save/4`, a checkbox per ability |
  | `plugin:<id>` | `MishkaAutomation.Settings.StandIns.save_plugin_settings/4`, the plugin's keys |
  | `provider:<id>` | `MishkaAutomation.Settings.Providers.save_limits/4`, the provider's limits |
  | `provider_setup:<id>` | `MishkaAutomation.Settings.Providers.save_setup/4`, its name, address and wire |
  | `provider_model:<id>` | `MishkaAutomation.Settings.Providers.add_model/4`, a model by its id |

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
      description "Saves one setting window of the site by its `setting`: what a role may do, a plugin's own settings or a provider's limits."
      accept [:setting, :values]
      manual MishkaAutomation.Settings.StandInForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :setting, :string, public?: true
    attribute :values, :map, public?: true
  end
end

defmodule MishkaAutomation.Settings.StandInForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.StandInForm` by its `setting` for its site
  (`MishkaAutomation.Helpers.FormSite`). A checkbox
  left off is not posted, so the chosen ones are the keys posted as on.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.{Providers, Roles, StandIns}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    setting = Ash.Changeset.get_attribute(changeset, :setting) || ""
    values = Ash.Changeset.get_attribute(changeset, :values) || %{}

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, _saved} <- save(actor, site_id, setting, values) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         setting: setting,
         values: values
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :values, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp save(actor, site_id, "role:" <> role, values),
    do: Roles.save(actor, site_id, role, chosen(values))

  defp save(actor, site_id, "plugin:" <> id, values),
    do: StandIns.save_plugin_settings(actor, site_id, id, values)

  defp save(actor, site_id, "provider:" <> id, values),
    do: Providers.save_limits(actor, site_id, id, values)

  defp save(actor, site_id, "provider_setup:" <> id, values),
    do: Providers.save_setup(actor, site_id, id, values)

  defp save(actor, site_id, "provider_model:" <> id, values),
    do: Providers.add_model(actor, site_id, id, values)

  defp save(_actor, _site_id, _setting, _values), do: {:error, :refused}

  defp chosen(values), do: for({name, on} <- values, on in [true, "true", "on"], do: name)
end
