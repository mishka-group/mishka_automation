# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.CmsAccess do
  @moduledoc """
  The CMS permissions that open Automation to a person, changed from People (#32, #62) through the
  core's own actions on `MishkaCmsCore.Accounts.User` (`:add_permission`, `:remove_permission`)
  as the person on the page, so the core's policies decide: a holder of the permission area
  (`admin:dashboard:permission`) changes them, a master for anyone and a site's holder for the
  users of its own site, never for themselves; what is granted stays within what the granter holds.

    * `take_all/2` takes away the permissions that give a person all of Automation as they are
      (`admin:dashboard:automation:*`, `admin:api:automation:*`); `give/3` gives them back (Undo).
    * `take/3` takes the permissions given, and `give/3` gives them: "Who has ..." of Settings
      (`MishkaAutomation.People.Holders`).
    * `open/2` gives a person who holds nothing under `admin:dashboard:automation` the one that
      lets them open Automation and its workflows (`admin:dashboard:automation:workflow`), so a role
      given on People is a role they can use.

  Automation adds nothing to the core: it calls its public actions.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.People.Roster
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.{Permission, User}

  @area ["admin:dashboard:permission", "admin:api:permission"]
  @users ["admin:dashboard:user", "admin:api:user"]
  @open "admin:dashboard:automation:workflow"
  @all "admin:dashboard:automation:*"

  @doc "The permission `open/2` gives: it opens Automation and its workflows."
  @spec open_permission() :: String.t()
  def open_permission, do: @open

  @doc """
  Whether `reader` may change the CMS permissions of `user`: `:ok`, or `{:error, sentence}` with
  why not (they hold no permission area, or it is themselves). The core's policy decides again on
  the save.
  """
  @spec may_change(map() | nil, map()) :: :ok | {:error, String.t()}
  def may_change(%{id: id}, %{id: id}),
    do: {:error, gettext("You cannot change your own permissions.")}

  def may_change(reader, _user), do: may_change(reader)

  @doc "Whether `reader` may change the CMS permissions of anybody but themselves, as `may_change/2` says it."
  @spec may_change(map() | nil) :: :ok | {:error, String.t()}
  def may_change(reader) do
    case AccessPermissions.match?(reader, %{}, permissions: @area) do
      true ->
        :ok

      false ->
        {:error,
         gettext(
           "Changing a person's permissions needs the permission area of the CMS (admin:dashboard:permission)."
         )}
    end
  end

  @doc """
  Whether `reader` may open the CMS's Users page: they hold the user area (`admin:dashboard:user`). A
  page links there only for them; anybody else would be refused.
  """
  @spec opens_users?(map() | nil) :: boolean()
  def opens_users?(reader), do: AccessPermissions.match?(reader, %{}, permissions: @users)

  @doc """
  The person `user_id` with their permissions, read with no tenant and no policy (the page is
  gated), nil when there is nobody.
  """
  @spec user(String.t()) :: map() | nil
  def user(user_id) do
    User
    |> Ash.Query.filter(id == ^user_id)
    |> Ash.Query.load(permissions: [:id, :name])
    |> Ash.read_one!(authorize?: false, tenant: nil)
  end

  @doc """
  Whether `user` (loaded with permissions) would still open a part of Automation without the
  permissions that give them all of it: they hold `admin:dashboard:automation:<area>`.
  """
  @spec keeps_a_part?(map()) :: boolean()
  def keeps_a_part?(user) do
    Enum.any?(user.permissions, fn %{name: name} ->
      name != @all and AccessPermissions.covers?(@all, name)
    end)
  end

  @doc """
  Takes from `user` (loaded with permissions) the permissions that give them all of Automation,
  as `reader`, in one transaction: every one or none, so a failure never leaves half of them.
  `{:ok, ids}`: the ids taken, for `give/3`.
  """
  @spec take_all(map(), map()) :: {:ok, [String.t()]} | {:error, term()}
  def take_all(user, reader) do
    ids = user |> Roster.all_parts() |> Enum.map(& &1.id)

    with :ok <- each(user, :remove_permission, ids, reader), do: {:ok, ids}
  end

  @doc """
  Gives `user` the permissions `ids` again, as `reader`, in one transaction: the Undo of
  `take_all/2`, which gives back exactly what it took or nothing.
  """
  @spec give(map(), [String.t()], map()) :: :ok | {:error, term()}
  def give(user, ids, reader), do: each(user, :add_permission, ids, reader)

  @doc "Takes the permissions `ids` from `user`, as `reader`, in one transaction: every one or none."
  @spec take(map(), [String.t()], map()) :: :ok | {:error, term()}
  def take(user, ids, reader), do: each(user, :remove_permission, ids, reader)

  defp each(user, action, ids, reader) do
    User
    |> Ash.transact(fn -> Enum.reduce_while(ids, :ok, &step(user, action, &1, reader, &2)) end)
    |> done()
  end

  defp step(user, action, id, reader, :ok) do
    case change(user, action, id, reader) do
      {:ok, _user} -> {:cont, :ok}
      {:error, error} -> {:halt, {:error, error}}
    end
  end

  defp done({:ok, :ok}), do: :ok
  defp done({:error, error}), do: {:error, error}

  @doc """
  Gives the person `user_id` the permission that opens Automation (`open_permission/0`) when they
  hold nothing under `admin:dashboard:automation` and `reader` may change their permissions
  (`may_change/2`): `{:ok, permission_id}` when it was given, `{:ok, nil}` when nothing was
  (they open it already, the reader may not, or the CMS has no such permission). A refusal of the
  core is `{:ok, nil}` too: the role stands, and the page says they cannot open Automation yet.
  """
  @spec open(String.t(), map()) :: {:ok, String.t() | nil}
  def open(user_id, reader) do
    with %{} = user <- user(user_id),
         false <- Roster.opens?(user),
         :ok <- may_change(reader, user),
         %{id: id} <- permission(@open),
         {:ok, _user} <- change(user, :add_permission, id, reader) do
      {:ok, id}
    else
      _nothing -> {:ok, nil}
    end
  end

  @doc "Takes from `user_id` the permission `id` that `open/2` gave, as `reader`: its Undo."
  @spec close(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def close(user_id, id, reader) do
    case user(user_id) do
      nil ->
        {:error, :gone}

      user ->
        with {:ok, _user} <- change(user, :remove_permission, id, reader), do: :ok
    end
  end

  @doc "The id of the CMS permission that gives all of Automation, nil when the CMS has none."
  @spec all_permission_id() :: String.t() | nil
  def all_permission_id do
    with %{id: id} <- permission(@all), do: id
  end

  defp permission(name) do
    Permission
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(authorize?: false)
  end

  defp change(user, action, id, reader) do
    user
    |> Ash.Changeset.for_update(action, %{permission_id: id}, actor: reader, tenant: user.site_id)
    |> Ash.update()
  end
end
