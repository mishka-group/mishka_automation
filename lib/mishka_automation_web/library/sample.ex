# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Sample do
  @moduledoc """
  What the Library (#35) and One tool (#64) draw from samples, because it needs AI steps, bots
  or the MCP hub, none of which Automation has yet: the AI step of "How one step is put
  together", the evals button, how many AI steps and bots may call a tool and its group on the
  MCP hub. The skills are real (`MishkaAutomation.Skills.library/1`, #262). Every value is shaped as the real one will be, so the page does not
  change when it is real. Each function carries the `# TODO:` that says what makes it real, and
  `TODO.md` lists them under "Library".

  The numbers of a tool are made from its name, so a tool always shows the same ones. How much a
  tool is used by workflows is real (`MishkaAutomation.Tools.Use`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The Evals button of the head: `{text, look}`."
  # TODO: count the Library's eval cases once eval suites exist
  @spec evals() :: String.t()
  def evals, do: gettext("Evals: {$pass} of {$all} pass", pass: 58, all: 62)

  @doc """
  "How one step is put together": the sample AI step and its five parts, each
  `%{key:, label:, value:, note:, icon:, tone:}`.
  """
  # TODO: draw a real AI step of the site (its model, tools, skills, checks and guard) once AI steps exist
  @spec anatomy() :: %{title: String.t(), key: String.t(), parts: [map()]}
  def anatomy do
    %{
      title: gettext("Draft the post"),
      key: "ai.agent",
      parts: [
        part(
          "model",
          gettext("Model"),
          "Claude Sonnet 5.5",
          gettext("effort medium · falls back to Opus"),
          "spark",
          :l
        ),
        part(
          "tools",
          gettext("Tools"),
          gettext("3 tools"),
          gettext("2 run alone · 1 asks first"),
          "plug",
          :b
        ),
        part(
          "skills",
          gettext("Skills"),
          gettext("2 skills"),
          gettext("House style, Humanizer"),
          "book",
          :g
        ),
        part(
          "checks",
          gettext("Checks"),
          gettext("Content, standard"),
          gettext("links, grammar, a rubric judge"),
          "beaker",
          :a
        ),
        part(
          "guard",
          gettext("Guard"),
          gettext("Level 2 · $0.40 a run"),
          gettext("at most 12 rounds, 2 fix rounds"),
          "shield",
          :r
        )
      ]
    }
  end

  defp part(key, label, value, note, icon, tone),
    do: %{key: key, label: label, value: value, note: note, icon: icon, tone: tone}

  @doc """
  How many AI steps and bots may call the tool `name`: `%{steps:, bots:}`, made from its name. The
  tool page's "One thing, used three ways" draws it under its "Sample" chip.
  """
  # TODO: count the AI steps and bots that may call a tool once they exist
  @spec ai_callers(String.t()) :: %{steps: non_neg_integer(), bots: non_neg_integer()}
  def ai_callers(name) do
    seed = :erlang.phash2(name, 997)
    %{steps: rem(seed, 90) + 2, bots: rem(seed, 4)}
  end
end
