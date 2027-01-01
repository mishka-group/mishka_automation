# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.FormSite do
  @moduledoc """
  The site a settings form with no table saves for (`MishkaAutomation.Settings.LimitsForm`,
  `MishkaAutomation.Settings.JobsForm`, `MishkaAutomation.Settings.StandInForm`,
  `MishkaAutomation.Decisions.RulesForm`, `MishkaAutomation.Triggers.DefaultsForm`, #203).

  Each of those resources has a tenant (`strategy :context`, `global? true`), so a site admin's
  agent finds its save as a tool of their own site, as the page lets them save it. The site is
  the tenant the save is called with, or the actor's own when it names none:

    * a site admin saves for their own site, and is refused any other tenant;
    * a master a page or the hub hands as one site's admin
      (`MishkaCmsCore.Accounts.AdminSite.acting/2`) saves for that site;
    * a master on All sites saves for every site (`nil`), or for the tenant they name.

  A form that makes something has the site as a field instead (`MishkaAutomation.Helpers.SiteField`), and is
  saved as who the person is there (`there/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Scope

  @doc """
  The site `actor` saves for under `tenant`, or `:error` when `actor` may not act there.

      FormSite.of(nil, %{site_id: "a"})        #=> {:ok, "a"}
      FormSite.of("a", %{site_id: "a"})        #=> {:ok, "a"}
      FormSite.of("b", %{site_id: nil})        #=> {:ok, "b"}
      FormSite.of("b", %{site_id: "a"})        #=> :error
  """
  @spec of(String.t() | nil, map()) :: {:ok, String.t() | nil} | :error
  def of(nil, %{site_id: site_id}), do: {:ok, site_id}
  def of(site_id, %{site_id: site_id}), do: {:ok, site_id}
  def of(tenant, %{site_id: nil}) when is_binary(tenant), do: {:ok, tenant}
  def of(_tenant, _actor), do: :error

  @doc "Who `actor` is on the site the form was saved for: the one that was picked or handed, or their own."
  @spec there(Ash.Changeset.t(), map()) :: {:ok, map()} | {:error, Ash.Error.t()}
  def there(changeset, actor) do
    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || actor.site_id

    case Scope.at(actor, site_id) do
      nil ->
        {:error,
         InvalidAttribute.exception(field: :site_id, message: dgettext("errors", "Pick a site."))}

      there ->
        {:ok, there}
    end
  end
end
