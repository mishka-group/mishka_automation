# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Pack.Cms do
  @moduledoc "The pack \"CMS records\" (`cms`): that a change of the CMS is there and is seen."

  use MishkaAutomation.Evals.Pack,
    key: "cms",
    label: "CMS records",
    summary: "That what a step changed in the CMS is there and is seen.",
    icon: "data"
end
