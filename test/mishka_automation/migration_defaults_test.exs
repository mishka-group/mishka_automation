# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MigrationDefaultsTest do
  @moduledoc """
  AshPostgres cannot turn a non-empty list or map default into a migration default on its own:
  it logs "cannot be explicitly converted to an Ecto default" each time the migration generator
  runs (in dev, on every page load through `AshPhoenix.Plug.CheckCodegenStatus`) and leaves the
  column with no default. Every such attribute of an Automation table therefore names its
  default in the resource's postgres `migration_defaults`.
  """
  use ExUnit.Case, async: true

  test "every non-empty list or map default has a migration_defaults entry" do
    missing =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          Ash.DataLayer.data_layer(resource) == AshPostgres.DataLayer,
          configured = AshPostgres.DataLayer.Info.migration_defaults(resource),
          attribute <- Ash.Resource.Info.attributes(resource),
          needs_entry?(attribute.default),
          not Keyword.has_key?(configured, attribute.name),
          do: {resource, attribute.name}

    assert missing == []
  end

  defp needs_entry?([_ | _]), do: true
  defp needs_entry?(%_{}), do: false
  defp needs_entry?(default) when is_map(default), do: map_size(default) > 0
  defp needs_entry?(_default), do: false
end
