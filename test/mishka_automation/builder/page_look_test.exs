# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageLookTest do
  @moduledoc "The colours of a theme as a model is told them (`PageLook`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.PageLook

  doctest PageLook

  test "a kit's shades of a state do not push its own colours out" do
    shades = for shade <- 1..60, into: "", do: "--color-accent-hover-#{shade}: #111;"
    names = PageLook.named("@theme { #{shades} --color-base: #222; --color-accent: #333; }")

    assert Enum.take(names, 2) == ["base", "accent"]
    assert length(names) == 40
  end
end
