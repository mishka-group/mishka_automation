# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule OutsideShop.ThemeContractTest do
  use MishkaAutomation.Test.PluginCase, kind: :theme_parts, module: OutsideShop.Theme.Folders
end

defmodule OutsideShop.ThemeTest do
  @moduledoc """
  An extension's own rows in a site's theme (#215), with nothing of Automation changed for them:
  one module names them, one hook on `"automation:theme_parts"` adds it, and the export, the
  comparison, the publish and the undo carry them as they carry the CMS's own.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Theme
  alias MishkaCmsCore.Runtime.MediaCategory

  setup do
    :ok = plug_in(:theme_parts, OutsideShop.Theme.Hook)
    from = create_site!()
    summer = create_media_category!(site_id: from.id, name: "summer", description: "Sandals")
    create_media_category!(site_id: from.id, name: "beach", parent_id: summer.id)
    create_media_category!(site_id: from.id, name: "invoices")
    %{from: from, to: create_site!(), person: create_user_with_permissions!(["*"])}
  end

  defp folders(site) do
    MediaCategory
    |> Ash.Query.for_read(:read, %{}, tenant: site.id, authorize?: false)
    |> Ash.Query.sort(:name)
    |> Ash.read!()
  end

  test "its rows travel with their links by name, and an undo puts each back", ctx do
    old = create_media_category!(site_id: ctx.to.id, name: "summer", description: "Boots")

    {:ok, bundle} = Theme.export(ctx.from.id, ctx.person, parts: ["outside_shop.folders"])
    items = bundle["parts"]["outside_shop.folders"]

    assert Enum.map(items, &{&1["name"], &1["links"]["inside"]}) == [
             {"beach", "summer"},
             {"summer", nil}
           ]

    {:ok, %{"import_id" => id, "items" => said}} = Theme.bring(ctx.to.id, ctx.person, bundle)

    assert [
             %{"name" => "beach", "change" => "create"},
             %{"name" => "summer", "change" => "update", "fields" => ["description"]}
           ] = said

    assert {:ok, %{"state" => "published"}} = Theme.publish(ctx.to.id, ctx.person, id)
    assert [%{name: "beach", parent_id: inside}, %{name: "summer"} = summer] = folders(ctx.to)
    assert inside == old.id and summer.id == old.id and summer.description == "Sandals"

    assert {:ok, %{"state" => "undone"}} = Theme.undo(ctx.to.id, ctx.person, id)
    assert [%{name: "summer", description: "Boots"}] = folders(ctx.to)
  end

  test "a site without the extension says which part it does not know", ctx do
    {:ok, bundle} = Theme.export(ctx.from.id, ctx.person, parts: ["outside_shop.folders"])
    renamed = %{"nobody.folders" => bundle["parts"]["outside_shop.folders"]}

    assert {:error, sentence} =
             Theme.compare(ctx.to.id, ctx.person, %{bundle | "parts" => renamed})

    assert unmarked(sentence) ==
             "This site has no part nobody.folders: the extension it belongs to is not installed."
  end
end
