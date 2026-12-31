# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubGuideLinksTest do
  @moduledoc """
  The walks of the hub's guide (`docs/artifacts/guides/17-mcp-hub`) for whoever checks the hub by hand
  (#205): each of the plan's eight parts and a web service as tools has one, and each link of a page of Automation leads to one.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.Routes

  @guide "docs/artifacts/guides/17-mcp-hub/index.html"
  @admin "/admin/dashboard"

  setup_all do
    %{page: @guide |> File.read!() |> LazyHTML.from_document()}
  end

  test "each part has a walk with a link, and each link leads to a page", ctx do
    for part <- 1..9,
        do: assert([_ | _] = links(ctx.page, "#test-#{part} a"), "part #{part} has no link")

    pages =
      for {:live, path, _module, _action} <- Routes.routes(:admin),
          do: String.split(path, "/", trim: true)

    asked = for @admin <> "/automation" <> _ = path <- links(ctx.page, "a"), do: path
    assert [_ | _] = asked
    assert Enum.reject(asked, fn path -> Enum.any?(pages, &leads?(path, &1)) end) == []
  end

  defp links(page, selector) do
    for link <- LazyHTML.query(page, selector),
        "http://localhost:4030" <> _ = address <- LazyHTML.attribute(link, "href"),
        do: URI.parse(address).path
  end

  defp leads?(@admin <> path, route) do
    asked = String.split(path, "/", trim: true)

    length(asked) == length(route) and
      asked
      |> Enum.zip(route)
      |> Enum.all?(fn {word, part} -> part == word or String.starts_with?(part, ":") end)
  end
end
