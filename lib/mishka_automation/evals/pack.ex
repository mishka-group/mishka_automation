# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Pack do
  @moduledoc """
  A pack of checks (#337): a name for checks a step uses together. A check says itself which pack it
  is in (`pack` of its `MishkaAutomation.Evals.Grader`) and from which profile it is on
  (`profiles`), so an extension adds a check to a pack that is there, or brings a pack of its own on
  `"automation:checks:packs"` (`MishkaAutomation.Plugins`, the `:check_packs` kind):

      defmodule MyShop.Checks.Offers do
        use MishkaAutomation.Evals.Pack,
          key: "my_shop.offers",
          label: "Offers",
          summary: "Every text that names a price.",
          icon: "tag"
      end

  With `starts: true` a step that starts from a set of checks (Light, Standard or Strict,
  `MishkaAutomation.Evals.Profile`) gets the pack too.

  A pack may also ask a check that is there with options of its own (`checks/0`), such as the length of
  a title:

      @impl true
      def checks,
        do: [
          %{
            "check" => "rule.length",
            "name" => gettext("Title length"),
            "options" => %{"path" => "output.title", "unit" => "letters", "most" => 60},
            "from" => "standard"
          }
        ]

  The core's are `content` and `cms`. A pack a site makes by hand is a row
  (`MishkaAutomation.CheckPack`), as is what a site adds to a plugin's pack or that it switched one
  off; `MishkaAutomation.Evals.Packs` reads them together.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :icon, String.t(),
      default: "shield",
      derives: "validate(string, not_empty, max_len=40)",
      doc: "The icon of its card."

    field :starts, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "A step that starts from a set of checks gets this pack."

    callback :checks, [], [map()],
      optional: true,
      doc: """
      The installed checks it asks with options of its own, after those that name it: `check` (a key),
      `name`, `options`, `from` (`light`, `standard` or `strict`, which has it on), `when_fails` and
      `timeout_seconds`, as a step's own line has them.
      """
  end
end
