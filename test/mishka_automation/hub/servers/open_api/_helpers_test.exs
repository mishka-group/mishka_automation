# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.OpenApi.HelpersTest do
  @moduledoc "References inside an OpenAPI description, and its texts as they are kept."
  use ExUnit.Case, async: true

  import MishkaAutomation.Hub.Servers.OpenApi.Helpers

  doctest MishkaAutomation.Hub.Servers.OpenApi.Helpers, import: true

  test "a reference that names a value, a part that is not there or itself is nothing" do
    document = %{"a" => %{"b" => "text", "me" => %{"$ref" => "#/a/me"}}, "yes" => true}

    assert at("#/yes", document) == true

    for ref <- ["#/a/b", "#/a/b/c", "#/none", "#", "a", "#/%zz"],
        do: assert(at(ref, document) == nil)

    assert resolved(%{"$ref" => "#/a/me"}, document) == nil
    assert resolved(%{"$ref" => "#/%61"}, document) == document["a"]
  end
end
