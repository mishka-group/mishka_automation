# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Pages do
  @moduledoc """
  The site's pages (`MishkaCmsCore.Runtime.Page`), the live ones. A page names its layout, and the
  page it is another language of.
  """
  use MishkaAutomation.Theme.Part,
    key: "pages",
    label: "Pages",
    summary: "The pages the theme is used by.",
    order: 90,
    resource: MishkaCmsCore.Runtime.Page,
    identity: [:name],
    fields: [
      :name,
      :title,
      :path,
      :section,
      :template,
      :description,
      :format,
      :priority,
      :extra,
      :content,
      :seo_tags,
      :schema,
      :events,
      :infos,
      :state,
      :resource_links,
      :helpers,
      :uploads,
      :active,
      :precompile,
      :permissions,
      :language
    ],
    links: [
      %{field: :layout_id, as: "layout", part: "layouts"},
      %{field: :language_group_id, as: "language_of", part: "pages"}
    ],
    unique: [:path],
    undo: :version
end
