# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaAutomation.InstallTest do
  @moduledoc "What `mix mishka_automation.install` adds to a host."
  use ExUnit.Case, async: true

  import Igniter.Test

  test "the fast parser of Markdown is added" do
    test_project()
    |> Igniter.compose_task("mishka_automation.install", [])
    |> assert_has_patch("mix.exs", """
    + |      {:mdex_native, "~> 0.5"}
    """)
  end

  test "a host that has it keeps its own line" do
    host = ~s'''
    defmodule Test.MixProject do
      use Mix.Project

      def project, do: [app: :test, version: "0.1.0", deps: deps()]

      defp deps do
        [
          {:mdex_native, "~> 0.5.2"}
        ]
      end
    end
    '''

    [files: %{"mix.exs" => host}]
    |> test_project()
    |> Igniter.compose_task("mishka_automation.install", [])
    |> assert_unchanged("mix.exs")
  end

  test "a server with no ready-made binary is left without it" do
    test_project()
    |> Igniter.compose_task("mishka_automation.install", ["--pure"])
    |> assert_unchanged("mix.exs")
  end
end
