# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.MishkaAutomation.Install do
    @shortdoc "Adds what Mishka Automation reads faster with"

    @moduledoc """
    #{@shortdoc}

        mix mishka_automation.install

    Adds `mdex_native` to the dependencies, the fast parser of Markdown. Automation works without it, with `mdex_pure`
    (`MishkaAutomation.Markdown`).

    ## Options

    * `--pure` - leaves `mdex_native` out, for a server it has no ready-made binary for.
    """
    use Igniter.Mix.Task

    @native {:mdex_native, "~> 0.5"}

    @impl Igniter.Mix.Task
    def info(_argv, _composing_task) do
      %Igniter.Mix.Task.Info{
        group: :mishka_automation,
        example: "mix mishka_automation.install",
        schema: [pure: :boolean]
      }
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      case igniter.args.options[:pure] do
        true ->
          igniter

        _native ->
          igniter
          |> Igniter.Project.Deps.add_dep(@native, on_exists: :skip)
          |> Igniter.add_task("deps.get")
      end
    end
  end
end
