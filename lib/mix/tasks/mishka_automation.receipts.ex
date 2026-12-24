# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaAutomation.Receipts do
  @shortdoc "Lists the newest agent receipts: what the CMS verified of each change"

  @moduledoc """
  Prints the newest saved agent receipts, a line each, as `MishkaAutomation.Receipts.recent/1` does in
  IEx:

      mix mishka_automation.receipts
      mix mishka_automation.receipts --site shop.example.com --status failed --since 60
      mix mishka_automation.receipts --operation blog:blog_post:publish --limit 5 --json

  `--site` is a site's host, its frontend domain or its id; `--since` a number of minutes. `--json`
  prints one JSON object a line, as `MishkaAutomation.Receipts.public/1` says a receipt, the newest
  last. It reads as a master of the CMS (`MishkaAutomation.Receipts.Terminal.developer/1`), never past
  the permissions, and changes nothing.
  """

  use Mix.Task

  alias MishkaAutomation.Receipts.Terminal

  @switches [
    site: :string,
    operation: :string,
    status: :string,
    since: :integer,
    limit: :integer,
    json: :boolean
  ]

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.start")
    {json?, opts} = Keyword.pop(opts, :json, false)

    case json? do
      true -> opts |> Terminal.list() |> Enum.reverse() |> Enum.each(&IO.puts(JSON.encode!(&1)))
      false -> Terminal.recent(opts)
    end
  end
end
