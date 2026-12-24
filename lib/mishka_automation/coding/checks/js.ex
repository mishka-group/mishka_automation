# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Js do
  @moduledoc """
  What the checks of a JavaScript or TypeScript project share: its packages, fetched once by the program
  whose lock file it has. The box needs Node, and the site's list of hosts needs `registry.npmjs.org`.
  """

  @doc "The line that runs before them."
  @spec setup() :: [String.t()]
  def setup do
    [
      """
      if test -f pnpm-lock.yaml; then npx --yes pnpm install --frozen-lockfile
      elif test -f yarn.lock; then npx --yes yarn install --frozen-lockfile
      elif test -f bun.lock || test -f bun.lockb; then npx --yes bun install --frozen-lockfile
      else npm ci; fi
      """
    ]
  end

  @doc "A line that runs `one` of the packages' own programs when the project has it, else `other`."
  @spec either({String.t(), String.t()}, {String.t(), String.t()}) :: String.t()
  def either({one, its}, {other, others}) do
    "if test -x node_modules/.bin/#{one}; then node_modules/.bin/#{one} #{its}; " <>
      "else node_modules/.bin/#{other} #{others}; fi"
  end

  @doc "A line that fails when the project has none of `programs`."
  @spec has([String.t()]) :: String.t()
  def has(programs), do: Enum.map_join(programs, " || ", &"test -x node_modules/.bin/#{&1}")

  @doc "Whether `file` holds JavaScript or TypeScript."
  @spec code?(String.t()) :: boolean()
  def code?(file),
    do: Path.extname(file) in ~w(.js .jsx .mjs .cjs .ts .tsx .mts .cts .vue .svelte .astro)

  @doc "A line that fails when `package.json` has no script `name`."
  @spec script(String.t()) :: String.t()
  def script(name),
    do: "node -e 'process.exit(require(\"./package.json\").scripts?.#{name} ? 0 : 1)'"
end
