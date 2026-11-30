# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Actor do
  @moduledoc """
  Who an engine job runs as: the person who started the run. The `AshOban.ActorPersister` of the
  engine's triggers keeps the user's id in the job (`store/1`) and loads the user with their
  permissions when the job runs (`lookup/1`), so a step acts as that person under the CMS's own
  policies, with the permissions they hold then. A run started by the system has no actor.

  `lookup/1` reads the user as the system (`authorize?: false`): there is no actor yet to read as,
  since finding one is what it is for.
  """

  use AshOban.ActorPersister

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @impl AshOban.ActorPersister
  def store(%{id: id}), do: %{"id" => id}

  @impl AshOban.ActorPersister
  def lookup(%{"id" => id}), do: User |> Ash.get(id, authorize?: false) |> found()
  def lookup(nil), do: {:ok, nil}

  defp found({:ok, user}), do: {:ok, AccessPermissions.with_permissions(user)}
  defp found({:error, error}), do: {:error, error}
end
