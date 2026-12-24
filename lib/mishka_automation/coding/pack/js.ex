# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Pack.Js do
  @moduledoc """
  The pack "JS and TypeScript" (`js`): its checks are the coding checks that name it
  (`MishkaAutomation.Coding.Check`), so they run on the site's server runner, which needs Node in its
  image.
  """

  use MishkaAutomation.Evals.Pack,
    key: "js",
    label: "JS and TypeScript",
    summary: "What a change of JavaScript or TypeScript needs before a person reads it.",
    icon: "code"
end
