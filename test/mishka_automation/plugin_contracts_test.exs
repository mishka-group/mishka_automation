# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Every core module of every plugin kind keeps the contract an extension's plugin is held to
# (`MishkaAutomation.Test.PluginCase`).
for kind <- [
      :step_families,
      :pipe_kinds,
      :group_modes,
      :join_rules,
      :failure_rules,
      :fallbacks,
      :card_classes,
      :connection_kinds,
      :trigger_types,
      :templates,
      :coding_agents,
      :coding_boxes,
      :wait_reasons,
      :theme_parts
    ],
    module <- MishkaAutomation.Plugins.core(kind) do
  defmodule Module.concat([MishkaAutomation.PluginContractsTest, module]) do
    use MishkaAutomation.Test.PluginCase, kind: kind, module: module, async: true
  end
end
