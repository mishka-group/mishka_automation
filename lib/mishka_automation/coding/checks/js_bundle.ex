# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.JsBundle.Options do
  @moduledoc "Where the project is, where its build lands, and how much its JavaScript may weigh."

  use GuardedStruct

  alias MishkaAutomation.Coding.Checks.Folder

  guardedstruct authorized_fields: true do
    field :folder, String.t(),
      default: ".",
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)",
      validator: {Folder, :folder},
      doc: "From the top of the repository, which is the start value."

    field :out, String.t(),
      default: "dist",
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)",
      validator: {Folder, :folder},
      doc: "The folder a build writes to, from the project's own folder."

    field :most_kb, integer(),
      default: 300,
      derives: "validate(integer, min_len=1, max_len=100000)",
      doc: "The most its JavaScript may weigh, compressed."
  end
end

defmodule MishkaAutomation.Coding.Checks.JsBundle do
  @moduledoc "The JavaScript that the script `build` of `package.json` leaves is under a limit, compressed."
  alias MishkaAutomation.Coding.Checks.Js

  use MishkaAutomation.Coding.Check,
    key: "js.bundle",
    label: "Bundle size",
    summary: "The JavaScript of a build stays under a limit.",
    order: 150,
    run: """
    CI=true npm run build || exit 1
    test -n "$(find "$out" -name '*.js' -type f)" || { echo "The build left no JavaScript in $out."; exit 1; }
    kb=$(( $(find "$out" -name '*.js' -type f -exec cat {} + | gzip -c | wc -c) / 1024 ))
    echo "$kb KB of JavaScript, compressed. The limit is $most_kb KB."
    test "$kb" -le "$most_kb"
    """,
    shown: "npm run build",
    needs: Js.script("build"),
    seconds: 900,
    setup: Js.setup(),
    pack: "js",
    profiles: [:strict],
    kind: :rule,
    picked?: true,
    settings: MishkaAutomation.Coding.Checks.JsBundle.Options
end
