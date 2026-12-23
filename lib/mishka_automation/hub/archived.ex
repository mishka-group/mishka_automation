# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Archived do
  @moduledoc """
  Whether the record a tried call named and did not find is one the person archived, or a
  colleague did (`MishkaAutomationWeb.Hub.Tried`). The door says the same of a record of another
  site, one the person may not see and one that never was; a person who may read the archive of
  the resource is told more.

  An `AshArchival` resource leaves its archived records out of every read but the ones it names
  (`exclude_read_actions`). Each of those that asks for nothing more is tried as the person, on
  the call's site, until one shows the record: what they may not read there stays unsaid. At most
  one query for each such read, and only after a call that found nothing.
  """

  require Ash.Query

  alias Ash.Resource.Info
  alias AshArchival.Resource.Info, as: Archival
  alias MishkaAutomation.Hub.{Caller, Tool}
  alias MishkaCmsCore.Accounts.AdminSite

  @doc "Whether `args` of a call of `tool` names an archived record that `caller` may read."
  @spec names?(Caller.t(), Tool.t(), map()) :: boolean()
  def names?(%Caller{} = caller, %Tool{resource: resource}, %{"id" => id})
      when is_binary(id) and is_atom(resource) and not is_nil(resource) do
    with true <- AshArchival.Resource in Spark.extensions(resource),
         [key] <- Info.primary_key(resource),
         {:ok, id} <- cast(resource, key, id) do
      resource
      |> Archival.archive_exclude_read_actions!()
      |> Enum.filter(&open?(resource, &1))
      |> Enum.any?(&shows?(&1, resource, [{key, id}], caller))
    else
      _no_archive_or_no_id -> false
    end
  end

  def names?(_caller, _tool, _args), do: false

  defp cast(resource, key, id) do
    %{type: type, constraints: constraints} = Info.attribute(resource, key)
    Ash.Type.cast_input(type, id, constraints)
  end

  # A read that needs nothing but the record's key.
  defp open?(resource, name) do
    case Info.action(resource, name) do
      %{type: :read, arguments: arguments} -> Enum.all?(arguments, & &1.allow_nil?)
      _none -> false
    end
  end

  defp shows?(action, resource, key, %Caller{user: user, site_id: site_id} = caller) do
    actor = if Caller.master?(caller), do: AdminSite.acting(user, site_id), else: user
    archived_at = Archival.archive_attribute!(resource)

    resource
    |> Ash.Query.for_read(action, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.do_filter(key)
    |> Ash.Query.filter(not is_nil(^Ash.Expr.ref(archived_at)))
    |> Ash.Query.limit(1)
    |> Ash.read(page: false)
    |> case do
      {:ok, [_archived]} -> true
      _none_or_refused -> false
    end
  end
end
