# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.SiteNamed do
  @moduledoc """
  The site a person names in a terminal, by its host, its frontend domain or its id, for the mix
  tasks and the IEx helpers. One query, read as the system: it answers an id, nothing else.
  """

  require Ash.Query

  alias MishkaCmsCore.Runtime.Site

  @doc "The id of the site `name` names, `{:error, sentence}` when none does."
  @spec id(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def id(name) do
    Site
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> named(name, uuid(name))
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %Site{id: id}} -> {:ok, id}
      {:ok, nil} -> {:error, "No site has the host or id #{name}."}
      {:error, error} -> {:error, Exception.message(error)}
    end
  end

  # Ecto.UUID.cast/1 takes any 16-byte binary as a raw id, so a host such as "example12345.com" would be one.
  defp uuid(name) when byte_size(name) == 36, do: Ecto.UUID.cast(name)
  defp uuid(_name), do: :error

  defp named(query, _name, {:ok, id}), do: Ash.Query.filter(query, id == ^id)

  defp named(query, name, :error),
    do: Ash.Query.filter(query, host == ^name or frontend_domain == ^name)
end
