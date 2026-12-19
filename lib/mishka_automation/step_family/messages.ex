# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Messages do
  @moduledoc """
  The core step family `messages`: steps that tell a person or a chat something, Send an email
  (`cms.send_email`), Send a message to a channel (`cms.send_message`, through a channel the site
  made, `MishkaAutomation.Channel`) and Notify people (`cms.notify`). They are `kind: :tool`, so the family comes
  after `actions` in the core list: it is shown after Actions and claims before it.

  The HTTP call, a CMS tool call, a Lua script, an approval and a question stay where they are.
  A plugin may replace this family with its own module of the key `messages`, or drop it; the
  steps it claimed then fall back to Actions (`MishkaAutomation.Plugins`, `:step_families`). A
  chat plugin's family claims its own send steps by their keys, as `MishkaAutomation.StepFamily`
  shows.
  """
  use MishkaAutomation.StepFamily,
    key: "messages",
    label: "Messages",
    summary: "Tell a person or a chat something. Most steps here reach outside the site.",
    tone: :message

  @keys ~w(cms.notify cms.send_email cms.send_message)

  @impl true
  def member?(%{key: key}), do: key in @keys
end
