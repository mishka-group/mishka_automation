# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Pack.Content do
  @moduledoc "The pack \"Content\" (`content`): what a text needs before anyone reads it."

  use MishkaAutomation.Evals.Pack,
    key: "content",
    label: "Content",
    summary: "What a text needs before anyone reads it.",
    icon: "doc",
    starts: true
end
