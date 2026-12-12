# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubServerSetup do
  @moduledoc """
  Holds an outside server's setup (`MishkaAutomation.HubServer`) to what the hub can use: an
  address `MishkaAutomation.Hub.Servers.address_problem/1` finds nothing wrong with, a kind and a
  sign-in a plugin of `"hub:server_kinds"` declares, and a shared key for a server that signs in
  with one (given now, or sealed before).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers

  @impl true
  def validate(changeset, _opts, _context) do
    with :ok <- address(Changeset.get_attribute(changeset, :url)),
         :ok <- kind(Changeset.get_attribute(changeset, :kind)),
         :ok <- auth(Changeset.get_attribute(changeset, :auth)) do
      key(changeset)
    end
  end

  defp address(url) do
    case Servers.address_problem(url) do
      nil -> :ok
      sentence -> {:error, field: :url, message: sentence}
    end
  end

  defp kind(key) do
    case Servers.kind(key) do
      nil ->
        {:error, field: :kind, message: gettext("No installed plugin knows this kind of server.")}

      _kind ->
        :ok
    end
  end

  defp auth(key) do
    case Servers.auth(key) do
      nil -> {:error, field: :auth, message: gettext("No installed plugin knows this sign-in.")}
      _auth -> :ok
    end
  end

  defp key(changeset) do
    given = Changeset.get_argument(changeset, :key)
    sealed = changeset.data && Map.get(changeset.data, :sealed_key)

    case {Changeset.get_attribute(changeset, :auth), given, sealed} do
      {"key", key, _sealed} when is_binary(key) and key != "" ->
        :ok

      {"key", _none, sealed} when is_binary(sealed) ->
        :ok

      {"key", _none, _sealed} ->
        {:error, field: :key, message: gettext("A shared key is needed.")}

      _other ->
        :ok
    end
  end
end
