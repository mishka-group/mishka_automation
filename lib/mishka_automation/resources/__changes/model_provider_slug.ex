# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelProviderSlug do
  @moduledoc """
  Keeps a new `MishkaAutomation.ModelProvider` off the address of a kind: a kind with no row yet, and a
  kind that is added again and again at an address, has its page under its key
  (`MishkaAutomation.Settings.Providers.find/2`), so a server named "OpenAI" or "Local" would hide it.
  Put after the slug is made; such a slug gets the first number the site has free, as a taken one does. One
  query for such a name, none for any other.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.{ModelProvider, Plugins}

  @impl true
  def change(changeset, _opts, _context) do
    slug = Ash.Changeset.get_attribute(changeset, :slug)
    kind = Ash.Changeset.get_attribute(changeset, :kind)

    case is_binary(slug) and of_a_kind?(slug, kind) do
      true -> Ash.Changeset.force_change_attribute(changeset, :slug, numbered(changeset, slug))
      false -> changeset
    end
  end

  defp numbered(changeset, slug) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    taken = taken(site_id)

    2
    |> Stream.iterate(&(&1 + 1))
    |> Stream.map(&"#{slug}-#{&1}")
    |> Enum.find(&(&1 not in taken))
  end

  # A master's own create with no site yet is refused by its validation.
  defp taken(nil), do: []

  defp taken(site_id) do
    ModelProvider
    |> Ash.Query.select([:slug])
    |> Ash.read!(authorize?: false, tenant: site_id, page: false)
    |> Enum.map(& &1.slug)
  end

  # A hosted kind's own first row takes the address of its kind.
  defp of_a_kind?(slug, kind) do
    case Plugins.fetch(:model_providers, slug) do
      {:ok, module} -> slug != kind or Plugins.values(module).needs != :key
      :error -> false
    end
  end
end
