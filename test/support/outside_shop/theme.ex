# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule OutsideShop.Theme do
  @moduledoc """
  The shop's own part of a site's theme (`MishkaAutomation.Theme`, #215): `OutsideShop.Theme.Folders`
  names the rows and the fields that travel, and `OutsideShop.Theme.Hook` adds it to
  `"automation:theme_parts"`. Its rows are the folders its pictures are kept in, one inside another.
  """
end

defmodule OutsideShop.Theme.Folders do
  @moduledoc "The shop's picture folders, each naming the folder it is in."

  use MishkaAutomation.Theme.Part,
    key: "outside_shop.folders",
    label: "Picture folders",
    summary: "The folders the shop's pictures are kept in.",
    order: 15,
    resource: MishkaCmsCore.Runtime.MediaCategory,
    identity: [:name],
    fields: [:name, :description],
    links: [%{field: :parent_id, as: "inside", part: "outside_shop.folders"}]

  # The folder of the shop's own invoices is no theme.
  @impl true
  def travels?(folder), do: folder.name != "invoices"
end

defmodule OutsideShop.Theme.Hook do
  @moduledoc "Adds the shop's part to the parts of a theme."
  use MishkaInstaller.Event.Hook, event: "automation:theme_parts", initial: %{priority: 50}

  @impl true
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [OutsideShop.Theme.Folders]}}
end
