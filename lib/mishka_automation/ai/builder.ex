# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder do
  @moduledoc """
  The Ash domain of an AI step's forms in the Builder (#266) and of the box a person asks the
  assistant in (#324). They have no table and no caller but the Builder's tabs, so they stand apart from `MishkaAutomation`, whose modules name no AI one
  (ADR 0041).
  """
  use Ash.Domain, otp_app: :mishka_automation, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.AI.Builder.PromptSetup
    resource MishkaAutomation.AI.Builder.ToolsSetup
    resource MishkaAutomation.AI.Builder.SkillsSetup
    resource MishkaAutomation.AI.Builder.NotesSetup
    resource MishkaAutomation.AI.Builder.AskAssistant
  end
end
