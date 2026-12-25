# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.Automation.Eval do
  @shortdoc "Runs eval suites and fails when one does not pass"

  @moduledoc """
  Runs the eval suites you name on a site of this CMS and prints what each gave. It exits with an error
  when one did not pass or could not run, so a plugin's CI stops on it:

      mix automation.eval --suite my_plugin
      mix automation.eval --suite automation.hub --suite "Refund answers" --site shop.example.com
      mix automation.eval --suite my_plugin --json

  `--suite` is a plugin's package (every suite that tests its parts or holds cases it ships), the key of what a
  suite tests, its name or its id. `--site` is the site's host, frontend domain or id, needed when the CMS has
  more than one. `--json` prints one JSON object a line.

  It asks a run as "Run it now" on the suite's page does (`MishkaAutomation.Evals.Terminal`): a suite that asks a
  model costs what it costs there, within its cap, and the run stays on its page.
  """

  use Mix.Task

  alias MishkaAutomation.Evals.Terminal

  @switches [suite: :keep, site: :string, json: :boolean]

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.start")

    asked = if(opts[:json], do: nil, else: &Mix.shell().info("running  " <> &1.shown_name))

    case opts
         |> Keyword.get_values(:suite)
         |> Terminal.run(site: opts[:site], asked: asked) do
      {:ok, outcomes} -> finish(outcomes, opts[:json] == true)
      {:error, sentence} -> Mix.raise(sentence)
    end
  end

  defp finish(outcomes, json?) do
    Enum.each(
      outcomes,
      &Mix.shell().info(if(json?, do: JSON.encode!(&1), else: Terminal.words(&1)))
    )

    case Enum.count(outcomes, &(not &1.passed)) do
      0 -> :ok
      count -> Mix.raise("#{count} of #{length(outcomes)} suites did not pass.")
    end
  end
end
