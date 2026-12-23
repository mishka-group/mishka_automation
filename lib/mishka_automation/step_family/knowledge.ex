# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.Knowledge do
  @moduledoc """
  The step family `knowledge` (#241): the Knowledge shelf of the builder's library, holding Search
  Knowledge (`knowledge.search`), Read a file (`knowledge.read_file`) and Keep a note
  (`knowledge.save`). It arrives on
  `"automation:step_families"` through `MishkaAutomation.Hooks.KnowledgeStepFamilies`, as another
  extension's family does, and its step types name it (`family: "knowledge"`).
  """
  use MishkaAutomation.StepFamily,
    key: "knowledge",
    label: "Knowledge",
    summary: "Search what the site keeps, read a file of it, and keep a note for the next run.",
    tone: :cms

  @impl true
  def member?(%{key: "knowledge." <> _rest}), do: true
  def member?(_info), do: false
end
