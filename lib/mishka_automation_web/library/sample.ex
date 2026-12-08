# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Sample do
  @moduledoc """
  What the Library (#35) and One tool (#64) draw from samples, because it needs AI steps, bots,
  skills or the MCP hub, none of which Automation has yet: the AI step of "How one step is put
  together", the skills, the evals button, and how much each tool is used (by steps and bots,
  its calls, who called it). Every value is shaped as the real one will be, so the page does not
  change when it is real. Each function carries the `# TODO:` that says what makes it real, and
  `TODO.md` lists them under "Library".

  The numbers of a tool are made from its name, so a tool always shows the same ones.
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
        "mishka-blog-style",
        gettext("House style"),
        "Writing",
        3,
        1240,
        gettext("A step writes or edits a post for the Mishka blog."),
        64,
        gettext("Content runs"),
        14,
        2,
        :a
      ),
      skill(
        "humanizer",
        gettext("Humanizer"),
        "Writing",
        1,
        2100,
        gettext("A draft is ready and must not read as machine-written."),
        58,
        gettext("Content runs"),
        22,
        3,
        :l
      ),
      skill(
        "brand-voice",
        gettext("Brand voice"),
        "Writing",
        2,
        640,
        gettext("Text names a product, a tagline or a claim about Mishka."),
        31,
        gettext("Content runs"),
        9,
        1,
        :g
      ),
      skill(
        "seo-title-and-description",
        gettext("SEO title and description"),
        "Writing",
        2,
        480,
        gettext("A post or a page needs its title tag and meta description."),
        44,
        gettext("Content runs"),
        12,
        1,
        :b
      ),
      skill(
        "release-notes",
        gettext("Release notes"),
        "Engineering",
        2,
        720,
        gettext("A step writes a changelog entry or release notes."),
        8,
        gettext("Engineering runs"),
        4,
        0,
        :n
      ),
      skill(
        "newsletter-tone",
        gettext("Newsletter tone"),
        "Writing",
        1,
        390,
        gettext("A step writes an email to the people who signed up."),
        5,
        gettext("Marketing runs"),
        3,
        0,
        :a
      ),
      skill(
        "translate-keep-terms",
        gettext("Translate and keep the terms"),
        "Writing",
        3,
        880,
        gettext("A step translates a page of the site or the docs."),
        3,
        gettext("Content runs"),
        2,
        1,
        :g
      ),
      skill(
        "triage-labels",
        gettext("Triage labels"),
        "Engineering",
        2,
        560,
        gettext("An issue comes in and needs its labels and an owner."),
        27,
        gettext("Engineering runs"),
        6,
        1,
        :b
      ),
      skill(
        "fix-a-failing-test",
        gettext("Fix a failing test"),
        "Engineering",
        4,
        1900,
        gettext("A test fails and a coding agent is asked to fix it."),
        12,
        gettext("Engineering runs"),
        3,
        0,
        :l
      ),
      skill(
        "answer-a-ticket",
        gettext("Answer a ticket"),
        "Support",
        3,
        1100,
        gettext("A support ticket needs a first answer from the docs."),
        41,
        gettext("Support runs"),
        5,
        2,
        :g
      ),
      skill(
        "refund-rules",
        gettext("Refund rules"),
        "Support",
        1,
        420,
        gettext("A customer asks for money back."),
        9,
        gettext("Support runs"),
        2,
        1,
        :r
      )
    ]
  end

  defp skill(id, title, cat, files, tokens, loads, pct, where, steps, bots, tone) do
    %{
      id: id,
      title: title,
      cat: cat,
      files: files,
      tokens: tokens,
      when: loads,
      pct: pct,
      where: where,
      steps: steps,
      bots: bots,
      tone: tone,
      off?: false
    }
  end

  @doc "The skills' categories, as the segments name them."
  @spec categories() :: [String.t()]
  def categories, do: ["Writing", "Engineering", "Support"]

  @doc """
  How much the tool `name` is used: `%{steps:, bots:, calls:, asked:, refused:, usual_ms:, bars:}`,
  made from its name. A turned-off tool has no calls today.
  """
  # TODO: count the AI steps and bots that may call each tool, and its calls, from the MCP hub's call log once AI steps, bots and the hub exist
  @spec tool_use(String.t(), atom()) :: map()
  def tool_use(name, policy \\ :alone) do
    seed = :erlang.phash2(name, 997)
    calls = rem(seed * 7, 1400) + 4

    %{
      steps: rem(seed, 90) + 2,
      bots: rem(seed, 4),
      calls: calls,
      asked: (policy == :ask && div(calls, 16)) || 0,
      refused: rem(seed, 3),
      usual_ms: 20 + rem(seed, 60),
      bars: for(hour <- 0..23, do: 4 + rem(seed + hour * 17, 30))
    }
  end

  @doc "The latest calls of a tool: each `%{at:, caller:, acts_as:, result:, ms:, sent:, back:}`."
  # TODO: read a tool's calls from the MCP hub's call log once AI steps, bots and the hub call tools
  @spec tool_calls(String.t()) :: [map()]
  def tool_calls(name) do
    now = DateTime.utc_now()

    [
      {2, gettext("Weekly digest"), :answered, 31},
      {9, gettext("Editor bot"), :answered, 44},
      {17, gettext("Publish a post"), :asked, nil},
      {26, gettext("Weekly digest"), :answered, 29},
      {41, gettext("A viewer"), :refused, 3},
      {58, gettext("Release watcher"), :answered, 52}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{minutes, caller, result, ms}, index} ->
      %{
        id: "#{name}-#{index}",
        at: DateTime.add(now, -minutes * 60, :second),
        caller: caller,
        acts_as: gettext("the workflow, at its level"),
        result: result,
        ms: ms,
        sent: ~s({"id": "#{1200 + index}"}),
        back: ~s({"ok": true})
      }
    end)
  end

  @doc "Where a tool is used: each `%{name:, where:, kind:, calls:, there:}`."
  # TODO: list the AI steps and bots that may call a tool once they exist
  @spec tool_used_by(String.t(), atom()) :: [map()]
  def tool_used_by(name, policy) do
    seed = :erlang.phash2(name, 97)

    [
      %{
        name: gettext("Draft the post"),
        where: gettext("Publish a post"),
        kind: gettext("AI step"),
        calls: 20 + rem(seed, 40),
        there: policy
      },
      %{
        name: gettext("Editor bot"),
        where: gettext("Content team"),
        kind: gettext("Bot"),
        calls: 4 + rem(seed, 9),
        there: stricter(policy)
      }
    ]
  end

  defp stricter(:alone), do: :ask
  defp stricter(policy), do: policy

  @doc "The MCP address a tool's group has on the hub: `{path, group}`."
  # TODO: read the tool's group from the MCP hub once it exists
  @spec hub_group(String.t()) :: {String.t(), String.t()}
  def hub_group(name) do
    group = name |> String.split(":") |> hd()
    {"/mcp/#{group}", gettext("%{group} tools", group: String.capitalize(group))}
  end
end
