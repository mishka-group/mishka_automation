# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.JsHooks do
  @moduledoc "The site's browser hooks (`MishkaCmsCore.Runtime.JsHook`)."
  use MishkaAutomation.Theme.Part,
    key: "js_hooks",
    label: "JavaScript hooks",
    summary: "The scripts its components run in a visitor's browser.",
    order: 20,
    resource: MishkaCmsCore.Runtime.JsHook,
    identity: [:name],
    fields: [
      :name,
      :description,
      :content,
      :format,
      :priority,
      :active,
      :lazy,
      :permissions,
      :npm,
      :modules
    ],
    undo: :version,
    runs: true
end
