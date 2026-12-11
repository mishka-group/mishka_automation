# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.MadeTest do
  @moduledoc "A `made` line keeps a link only when it is a path of the site itself."
  use ExUnit.Case, async: true

  alias MishkaAutomation.StepType.Made

  doctest Made

  test "a link to another host, or written to look like one, is dropped" do
    for link <- ["//evil.example", "/\\evil.example", "https://evil.example", "javascript:x", 7] do
      assert Made.local(link) == nil
    end

    assert Made.local("/admin/blog/7?tab=a") == "/admin/blog/7?tab=a"
  end
end
