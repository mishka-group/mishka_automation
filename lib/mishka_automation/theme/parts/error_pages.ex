# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.ErrorPages do
  @moduledoc """
  The site's error page (`MishkaCmsCore.Runtime.ErrorPage`). A site has one, so it is the same row
  under any name, and its path is the core's to write.
  """
  use MishkaAutomation.Theme.Part,
    key: "error_pages",
    label: "Error page",
    summary: "What a visitor sees when a page is missing or fails.",
    order: 50,
    resource: MishkaCmsCore.Runtime.ErrorPage,
    identity: [:name],
    fields: [
      :name,
      :root_layout_template,
      :format,
      :priority,
      :error_pages,
      :helpers,
      :active,
      :precompile,
      :extra
    ],
    single: true,
    undo: :version
end
