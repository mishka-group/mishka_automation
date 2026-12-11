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
  How much the tool `name` is used: `%{steps:, bots:, calls:, asked:, refused:, usual_ms:, bars:}`,
  made from its name, as the rules would make it: a tool that may never be called (`:never`) has
  no call, and every call to it is refused; a site with no workflow (`workflows?` false) uses no
  tool at all. A turned-off tool has no calls today; the page says so.
  """
  # TODO: count the AI steps and bots that may call each tool, and its calls, from the MCP hub's
  # call log once AI steps, bots and the hub exist
  @spec tool_use(String.t(), atom(), boolean()) :: map()
  def tool_use(name, policy \\ :alone, workflows? \\ true)

  def tool_use(_name, _policy, false),
    do: %{
      steps: 0,
      bots: 0,
      calls: 0,
      asked: 0,
      refused: 0,
      usual_ms: 0,
      bars: List.duplicate(0, 24)
    }

  def tool_use(name, :never, true) do
    use = tool_use(name, :alone, true)
    %{use | calls: 0, asked: 0, refused: use.calls, bars: List.duplicate(0, 24)}
  end

  def tool_use(name, policy, true) do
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

  @doc """
  The latest calls of a tool: each `%{at:, caller:, acts_as:, result:, ms:, sent:, back:}`. A tool
  that may never be called has only refused ones, and a site with no workflow none.
  """
  # TODO: read a tool's calls from the MCP hub's call log once AI steps, bots and the hub call tools
  @spec tool_calls(String.t(), atom(), boolean()) :: [map()]
  def tool_calls(name, policy \\ :alone, workflows? \\ true)

  def tool_calls(_name, _policy, false), do: []

  def tool_calls(name, policy, true) do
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
      {result, ms} = if policy == :never, do: {:refused, 2 + rem(index, 3)}, else: {result, ms}

      %{
        id: "#{name}-#{index}",
        at: DateTime.add(now, -minutes * 60, :second),
        caller: caller,
        acts_as: gettext("the workflow, at its level"),
        result: result,
        ms: ms,
        sent: ~s({"id": "#{1200 + index}"}),
        back: if(result == :refused, do: ~s({"refused": "never"}), else: ~s({"ok": true}))
      }
    end)
  end

  @doc """
  Where a tool is used: each `%{name:, where:, kind:, calls:, there:}`. Nothing on a site with no
  workflow; no call where it may never be called.
  """
  # TODO: list the AI steps and bots that may call a tool once they exist
  @spec tool_used_by(String.t(), atom(), boolean()) :: [map()]
  def tool_used_by(name, policy, workflows? \\ true)

  def tool_used_by(_name, _policy, false), do: []

  def tool_used_by(name, policy, true) do
    seed = :erlang.phash2(name, 97)
    calls = fn count -> if policy == :never, do: 0, else: count end

    [
      %{
        name: gettext("Draft the post"),
        where: gettext("Publish a post"),
        kind: gettext("AI step"),
        calls: calls.(20 + rem(seed, 40)),
        there: policy
      },
      %{
        name: gettext("Editor bot"),
        where: gettext("Content team"),
        kind: gettext("Bot"),
        calls: calls.(4 + rem(seed, 9)),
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
