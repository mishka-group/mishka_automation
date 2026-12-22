# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Skill.BlogPost do
  @moduledoc """
  The skill `writing-a-blog-post`, shipped on `"automation:skills"`
  (`MishkaAutomation.AI.Hooks.Skills`): how a draft of the template "A URL to a draft blog post,
  with approval" is written. A site that keeps a skill of the same name uses its own instead
  (`MishkaAutomation.Skills.live/2`).
  """

  @slug "writing-a-blog-post"

  @skill_md """
  ---
  name: writing-a-blog-post
  description: A step writes or changes a post for the site's blog.
  ---
  Write for a reader who has two minutes.

  - Open with what is new and why it matters to the reader, in one or two sentences.
  - One idea a paragraph, two to four sentences each. Break a long post with a few h2 headings that
    say what follows.
  - Short, plain sentences in the active voice. No sales words, no filler, no question the post does
    not answer.
  - Keep names, numbers and dates exactly as the facts give them. Leave out what they do not say.
  - Link the page the facts come from, once, at the end.
  - When you change a draft, do what the note asks, also when the facts do not hold it, and leave the
    rest as it was.
  """

  @doc "Its name, as a step names it in its `skills`."
  @spec slug() :: String.t()
  def slug, do: @slug

  @doc "Its folder, as `MishkaAutomation.Skills.plugins/0` reads it."
  @spec skill() :: map()
  def skill,
    do: %{
      title: "Writing a blog post",
      category: "writing",
      files: [%{path: "SKILL.md", text: @skill_md}]
    }
end
