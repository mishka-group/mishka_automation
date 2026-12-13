# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubOwnKey do
  @moduledoc """
  What a person may make for themselves on their account page (`MishkaAutomation.HubClient
  :issue_own`, #176), as the site's settings say (`MishkaAutomation.Hub.Settings`):

    * a group open to site users (`open_to: :site_user`) that the site opened to them; a person
      who is staff (`MishkaAutomation.Hub.Caller.staff?/1`) may use any group open to site users,
      as on every call (`MishkaAutomation.Hub.Auth.may_use?/2`);
    * a person of this site, or a master;
    * a life of 1 day to as many days as the site allows (90 unless set,
      `MishkaAutomation.Hub.Settings.site_user_days/1`); the action's argument has no bounds of
      its own, so the sentence names the site's limit;
    * fewer live keys of their own than the site allows (3 unless set), counted in one query once
      the group and the days pass.

  Each refusal is one sentence under its field, `:group` or `:ends_in_days`; a wrong group and
  wrong days are both refused at once.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Group, Settings}
  alias MishkaAutomation.HubClient

  @impl true
  def validate(changeset, _opts, %{actor: %{id: _id} = actor}) do
    site_id = changeset.tenant
    group = Catalog.group(Ash.Changeset.get_attribute(changeset, :group) || "")
    days = Ash.Changeset.get_argument(changeset, :ends_in_days) || 90

    with :ok <- of_site(actor, site_id),
         [] <- refusals([group_open(actor, site_id, group), days_allowed(site_id, days)]) do
      room(actor, site_id)
    else
      [_one | _more] = refused -> {:error, refused}
      {:error, _refused} = refused -> refused
    end
  end

  def validate(_changeset, _opts, _context),
    do: {:error, message: gettext("Sign in to make a key.")}

  defp of_site(%{site_id: nil}, _site_id), do: :ok
  defp of_site(%{site_id: site_id}, site_id), do: :ok

  defp of_site(_actor, _site_id),
    do: {:error, message: gettext("You are not a user of this site.")}

  defp group_open(actor, site_id, %Group{open_to: :site_user} = group) do
    with {:ok, caller} <- Caller.builder(%{user: actor, site_id: site_id, group: group.key}),
         true <- Auth.may_use?(caller, group) do
      :ok
    else
      _closed -> closed()
    end
  end

  defp group_open(_actor, _site_id, _group), do: closed()

  defp closed,
    do:
      {:error,
       field: :group, message: gettext("This site does not open this group to its users.")}

  defp refusals(checks), do: for({:error, refused} <- checks, do: refused)

  defp days_allowed(site_id, days) do
    most = Settings.site_user_days(site_id)

    case days in 1..most//1 do
      true ->
        :ok

      false ->
        {:error,
         field: :ends_in_days,
         message:
           plain("default", gettext_noop("A key here lasts from 1 to {$days} days."), days: most)}
    end
  end

  defp room(actor, site_id) do
    most = Settings.site_user_keys(site_id)

    live =
      HubClient
      |> Ash.Query.filter(
        kind == :key and user_id == ^actor.id and is_nil(revoked_at) and ends_at > now()
      )
      |> Ash.count!(tenant: site_id, authorize?: false)

    case live < most do
      true ->
        :ok

      false ->
        {:error,
         message:
           plain(
             "default",
             gettext_noop("You have {$count} keys already, the most this site allows."),
             count: most
           )}
    end
  end
end
