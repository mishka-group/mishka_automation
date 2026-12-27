# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelProviderSlug do
  @moduledoc """
  Keeps a new `MishkaAutomation.ModelProvider` off the address of a kind: a kind with no row yet, and a
  kind that is added again and again at an address, has its page under its key
  (`MishkaAutomation.Settings.Providers.find/2`), so a server named "OpenAI" or "Local" would hide it.
  Put after the slug is made; such a slug gets a number, as a taken one does.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Plugins

  @impl true
  def change(changeset, _opts, _context) do
    slug = Ash.Changeset.get_attribute(changeset, :slug)
    kind = Ash.Changeset.get_attribute(changeset, :kind)

    case is_binary(slug) and of_a_kind?(slug, kind) do
      true -> Ash.Changeset.force_change_attribute(changeset, :slug, slug <> "-2")
      false -> changeset
    end
  end

  # A hosted kind's own first row takes the address of its kind.
  defp of_a_kind?(slug, kind) do
    case Plugins.fetch(:model_providers, slug) do
      {:ok, module} -> slug != kind or Plugins.values(module).needs != :key
      :error -> false
    end
  end
end
