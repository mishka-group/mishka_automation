# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Dispatch.PushesTest do
  @moduledoc """
  Where a machine may push (#24): only to a repository its owner named, whole. The orders themselves are in
  `MishkaAutomation.Coding.Scenarios.PushTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Dispatch.Pushes

  doctest Pushes

  test "a repository is named whole: no owner, no host and no pattern names several" do
    for named <- [
          "https://github.com/acme",
          "https://github.com",
          "https://github.com/acme/*",
          ""
        ],
        do: refute(Pushes.may?(%{pushes: [named]}, "https://github.com/acme/shop.git"))

    refute Pushes.may?(%{pushes: []}, "https://github.com/acme/shop.git")

    refute Pushes.may?(
             %{pushes: ["https://code.test/acme/shop"]},
             "https://github.com/acme/shop.git"
           )
  end
end
