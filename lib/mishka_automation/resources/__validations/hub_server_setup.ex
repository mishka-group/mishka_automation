# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubServerSetup do
  @moduledoc """
  Holds an outside server's setup (`MishkaAutomation.HubServer`) to what the hub can use: an
  address `MishkaAutomation.Hub.Servers.address_problem/1` finds nothing wrong with, a kind and a
  sign-in a plugin of `"hub:server_kinds"` declares, and a shared key for a server that signs in
  with one (given now, or sealed before for the same address and header). An API
  (`MishkaAutomation.Hub.Servers.OpenApi`) needs the address of its description too, held to the
  same rules, and has no sign-in of each person.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers

  @impl true
  def validate(changeset, _opts, _context) do
    kind = Changeset.get_attribute(changeset, :kind)
    auth = Changeset.get_attribute(changeset, :auth)

    with :ok <- address(:url, Changeset.get_attribute(changeset, :url)),
         :ok <- kind(kind),
         :ok <- described(kind, Changeset.get_attribute(changeset, :spec)),
         :ok <- auth(auth),
         :ok <- signs_in(kind, auth) do
      key(changeset)
    end
  end

  defp address(field, url) do
    case Servers.address_problem(url) do
      nil -> :ok
      sentence -> {:error, field: field, message: sentence}
    end
  end

  defp described("openapi", nil),
    do: {:error, field: :spec, message: gettext("Give the address of its OpenAPI file.")}

  defp described(_kind, nil), do: :ok
  defp described(_kind, spec), do: address(:spec, spec)

  defp signs_in("openapi", auth) do
    case Servers.per_person?(auth) do
      true ->
        {:error,
         field: :auth,
         message:
           gettext("Not yet for an API. Pick one shared key, or no sign-in for public data.")}

      false ->
        :ok
    end
  end

  defp signs_in(_kind, _auth), do: :ok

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
        kept_where_it_was(changeset)

      {"key", _none, _sealed} ->
        {:error, field: :key, message: gettext("A shared key is needed.")}

      _other ->
        :ok
    end
  end

  # The sealed key goes only where it was given for: a changed host, scheme or port, or another
  # header, needs the key again, so a person who may edit a server but never saw its key cannot
  # send it to an address of their own.
  defp kept_where_it_was(changeset) do
    moved? =
      origin(Changeset.get_attribute(changeset, :url)) != origin(changeset.data.url) or
        Changeset.get_attribute(changeset, :key_header) != changeset.data.key_header

    case moved? do
      false ->
        :ok

      true ->
        {:error,
         field: :key,
         message:
           gettext(
             "Give the shared key again: a new address or header never gets the key kept for the old one."
           )}
    end
  end

  defp origin(url) when is_binary(url) do
    %URI{scheme: scheme, host: host, port: port} = URI.parse(url)
    {scheme && String.downcase(scheme), host && String.downcase(host), port}
  end

  defp origin(_url), do: nil
end
