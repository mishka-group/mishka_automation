# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.TaskChoicesTest do
  @moduledoc """
  The connections the form "New task" offers (#24): those to a place code is kept, of the form's site,
  that the picked project may use, and none before a project is picked.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Dev.Generator

  alias MishkaAutomation.Connection
  alias MishkaAutomationWeb.Coding.TaskChoices

  setup do
    site = create_site!()
    other = create_site!()
    shop = create_project!([name: "Shop"], tenant: site.id)
    blog = create_project!([name: "Blog"], tenant: site.id)

    [whole, shops, _blogs, _bearer, _elsewhere] =
      for {opts, site_id} <- [
            {[name: "Whole site"], site.id},
            {[name: "Shop only", who: :projects, project_ids: [shop.id]], site.id},
            {[name: "Blog only", who: :projects, project_ids: [blog.id]], site.id},
            {[name: "Not code", kind: "bearer", base_url: "https://api.example.com"], site.id},
            {[name: "Elsewhere"], other.id}
          ],
          do:
            [
              kind: "github",
              secret: "ghp_" <> "sample",
              base_url: "https://api.github.com",
              tenant: site_id,
              authorize?: false
            ]
            |> Keyword.merge(opts)
            |> connection()
            |> generate()

    %{site: site, shop: shop, offered: Enum.sort([whole.id, shops.id])}
  end

  defp offered(values) do
    Connection
    |> Ash.Query.for_read(:pick)
    |> TaskChoices.connections(%{field_values: values, defaults: %{}})
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
    |> Enum.sort()
  end

  test "only connections to code that the project may use", ctx do
    assert offered(%{site_id: ctx.site.id, project_id: ctx.shop.id}) == ctx.offered
  end

  test "none before a project is picked, or for what names none", ctx do
    for project_id <- [nil, "", "shop"],
        do: assert(offered(%{site_id: ctx.site.id, project_id: project_id}) == [])
  end
end
