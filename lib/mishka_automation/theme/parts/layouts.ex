# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Layouts do
  @moduledoc "The site's layouts (`MishkaCmsCore.Runtime.Layout`), the live ones: a draft stays where it is."
  use MishkaAutomation.Theme.Part,
    key: "layouts",
    label: "Layouts",
    summary: "The frame around its pages: header, menu and footer.",
    order: 40,
    resource: MishkaCmsCore.Runtime.Layout,
    identity: [:name],
    fields: [
      :name,
      :path,
      :description,
      :template,
      :format,
      :priority,
      :extra,
      :content,
      :resource_links,
      :seo_tags,
      :helpers,
      :active,
      :precompile,
      :permissions,
      :example
    ],
    unique: [:path],
    undo: :version
end
