# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SkillFormTest do
  @moduledoc """
  The `SKILL.md` New skill makes of what was typed (#65), and the folder the two forms of a skill
  hold: line ends as `\\n`, a row left empty dropped, a text without a path kept so the skill's own
  rules refuse it.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Library.{SkillFiles, SkillForm}
  alias MishkaAutomation.Skills

  doctest SkillForm

  test "a sentence with a quote, a colon and a line break is read back as it was typed" do
    text = SkillForm.skill_md("tone", "Any reply: \"hello\",\nor # a note.", "Be kind.")

    assert {:ok, %{name: "tone", description: said, instructions: "Be kind."}} =
             Skills.parse(text)

    assert said == "Any reply: \"hello\", or # a note."
  end

  test "a folder keeps what was typed and drops an empty row" do
    rows = [
      %{"path" => " a.md ", "text" => "One\r\nTwo"},
      %{"path" => "", "text" => " "},
      %{"path" => "", "text" => "No path"}
    ]

    assert SkillFiles.folder("Be kind.\r\n", rows) == [
             %{path: "SKILL.md", text: "Be kind.\n"},
             %{path: "a.md", text: "One\nTwo"},
             %{path: "", text: "No path"}
           ]
  end
end
