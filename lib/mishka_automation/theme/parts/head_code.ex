# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.HeadCode do
  @moduledoc "The code a master puts in the head of the site's pages (`MishkaCmsCore.Runtime.HeadCode`)."
  use MishkaAutomation.Theme.Part,
    key: "head_code",
    label: "Head code",
    summary: "The tags every page carries in its head, such as an analytics script.",
    order: 60,
    resource: MishkaCmsCore.Runtime.HeadCode,
    identity: [:name],
    fields: [:name, :code, :scope, :paths, :origins, :published],
    actions: :master,
    runs: true
end
