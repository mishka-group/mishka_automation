# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Components do
  @moduledoc "The site's own components (`MishkaCmsCore.Runtime.Component`)."
  use MishkaAutomation.Theme.Part,
    key: "components",
    label: "Components",
    summary: "The blocks its layouts and pages are built of.",
    order: 30,
    resource: MishkaCmsCore.Runtime.Component,
    identity: [:name],
    fields: [
      :name,
      :description,
      :template,
      :body,
      :format,
      :priority,
      :extra,
      :attrs,
      :slots,
      :helpers,
      :active,
      :precompile,
      :required,
      :stateful,
      :permissions,
      :examples,
      :type,
      :dependencies
    ],
    undo: :version
end
