# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MadePack do
  @moduledoc """
  The key of a `MishkaAutomation.CheckPack` is of a pack made on the site (`made: true`), or of one an
  installed plugin brings (`made: false`): the name and the note of a plugin's pack are the plugin's.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Plugins

  @impl true
  def validate(changeset, opts, _context) do
    key = Changeset.get_attribute(changeset, :key) || ""
    brought? = match?({:ok, _pack}, Plugins.fetch(:check_packs, key))

    cond do
      brought? != opts[:made] and (brought? or made?(key)) -> :ok
      opts[:made] -> {:error, field: :key, message: gettext("A plugin brings this pack.")}
      true -> {:error, field: :key, message: gettext("No plugin brings this pack now.")}
    end
  end

  defp made?(key), do: String.starts_with?(key, "made.")
end
