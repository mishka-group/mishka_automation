# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Every core group mode, join rule, failure rule, fallback, card class, connection kind, trigger type
# and template keeps the contract an extension's plugin is held to (`MishkaAutomation.Test.PluginCase`).
for kind <- [
      :group_modes,
      :join_rules,
      :failure_rules,
      :fallbacks,
      :card_classes,
      :connection_kinds,
      :trigger_types,
      :templates
    ],
    module <- MishkaAutomation.Plugins.core(kind) do
  defmodule Module.concat([MishkaAutomation.PluginContractsTest, module]) do
    use MishkaAutomation.Test.PluginCase, kind: kind, module: module, async: true
  end
end
