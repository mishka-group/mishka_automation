# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Sample do
  @moduledoc """
  What the Library (#35) and One tool (#64) draw from samples, because it needs AI steps, bots,
  skills or the MCP hub, none of which Automation has yet: the AI step of "How one step is put
  together", the skills, the evals button, how many AI steps and bots may call a tool and its
  group on the MCP hub. Every value is shaped as the real one will be, so the page does not
  change when it is real. Each function carries the `# TODO:` that says what makes it real, and
  `TODO.md` lists them under "Library".

  The numbers of a tool are made from its name, so a tool always shows the same ones. How much a
  tool is used by workflows is real (`MishkaAutomation.Tools.Use`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The Evals button of the head: `{text, look}`."
  # TODO: count the Library's eval cases once eval suites exist
  @spec evals() :: String.t()
  def evals, do: gettext("Evals: %{pass} of %{all} pass", pass: 58, all: 62)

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

  @doc "The skills of the site, each `%{id:, title:, cat:, files:, tokens:, when:, pct:, where:, steps:, bots:, tone:, off?:}`."
  # TODO: list the site's skill folders and how often each loads once the skills plugin exists
  @spec skills() :: [map()]
  def skills do
    [
      skill(
        id: "mishka-blog-style",
        title: gettext("House style"),
        cat: "Writing",
        files: 3,
        tokens: 1240,
        when: gettext("A step writes or edits a post for the Mishka blog."),
        pct: 64,
        where: gettext("Content runs"),
        steps: 14,
        bots: 2,
        tone: :a
      ),
      skill(
        id: "humanizer",
        title: gettext("Humanizer"),
        cat: "Writing",
        files: 1,
        tokens: 2100,
        when: gettext("A draft is ready and must not read as machine-written."),
        pct: 58,
        where: gettext("Content runs"),
        steps: 22,
        bots: 3,
        tone: :l
      ),
      skill(
        id: "brand-voice",
        title: gettext("Brand voice"),
        cat: "Writing",
        files: 2,
        tokens: 640,
        when: gettext("Text names a product, a tagline or a claim about Mishka."),
        pct: 31,
        where: gettext("Content runs"),
        steps: 9,
        bots: 1,
        tone: :g
      ),
      skill(
        id: "seo-title-and-description",
        title: gettext("SEO title and description"),
        cat: "Writing",
        files: 2,
        tokens: 480,
        when: gettext("A post or a page needs its title tag and meta description."),
        pct: 44,
        where: gettext("Content runs"),
        steps: 12,
        bots: 1,
        tone: :b
      ),
      skill(
        id: "release-notes",
        title: gettext("Release notes"),
        cat: "Engineering",
        files: 2,
        tokens: 720,
        when: gettext("A step writes a changelog entry or release notes."),
        pct: 8,
        where: gettext("Engineering runs"),
        steps: 4,
        bots: 0,
        tone: :n
      ),
      skill(
        id: "newsletter-tone",
        title: gettext("Newsletter tone"),
        cat: "Writing",
        files: 1,
        tokens: 390,
        when: gettext("A step writes an email to the people who signed up."),
        pct: 5,
        where: gettext("Marketing runs"),
        steps: 3,
        bots: 0,
        tone: :a
      ),
      skill(
        id: "translate-keep-terms",
        title: gettext("Translate and keep the terms"),
        cat: "Writing",
        files: 3,
        tokens: 880,
        when: gettext("A step translates a page of the site or the docs."),
        pct: 3,
        where: gettext("Content runs"),
        steps: 2,
        bots: 1,
        tone: :g
      ),
      skill(
        id: "triage-labels",
        title: gettext("Triage labels"),
        cat: "Engineering",
        files: 2,
        tokens: 560,
        when: gettext("An issue comes in and needs its labels and an owner."),
        pct: 27,
        where: gettext("Engineering runs"),
        steps: 6,
        bots: 1,
        tone: :b
      ),
      skill(
        id: "fix-a-failing-test",
        title: gettext("Fix a failing test"),
        cat: "Engineering",
        files: 4,
        tokens: 1900,
        when: gettext("A test fails and a coding agent is asked to fix it."),
        pct: 12,
        where: gettext("Engineering runs"),
        steps: 3,
        bots: 0,
        tone: :l
      ),
      skill(
        id: "answer-a-ticket",
        title: gettext("Answer a ticket"),
        cat: "Support",
        files: 3,
        tokens: 1100,
        when: gettext("A support ticket needs a first answer from the docs."),
        pct: 41,
        where: gettext("Support runs"),
        steps: 5,
        bots: 2,
        tone: :g
      ),
      skill(
        id: "refund-rules",
        title: gettext("Refund rules"),
        cat: "Support",
        files: 1,
        tokens: 420,
        when: gettext("A customer asks for money back."),
        pct: 9,
        where: gettext("Support runs"),
        steps: 2,
        bots: 1,
        tone: :r
      )
    ]
  end

  defp skill(fields) do
    fields
    |> Map.new()
    |> Map.put(:off?, false)
  end

  @doc "The skills' categories, as the segments name them."
  @spec categories() :: [String.t()]
  def categories, do: ["Writing", "Engineering", "Support"]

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

  @doc "The MCP address a tool's group has on the hub: `{path, group}`."
  # TODO: read the tool's group from the MCP hub once it exists
  @spec hub_group(String.t()) :: {String.t(), String.t()}
  def hub_group(name) do
    group = name |> String.split(":") |> hd()
    {"/mcp/#{group}", gettext("%{group} tools", group: String.capitalize(group))}
  end
end
