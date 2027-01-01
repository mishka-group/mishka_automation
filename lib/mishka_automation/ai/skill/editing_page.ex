# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Skill.EditingPage do
  @moduledoc """
  The skill `editing-a-page`, shipped on `"automation:skills"` (`MishkaAutomation.AI.Hooks.Skills`): how
  the assistant of the page editor changes what a person has open (`MishkaAutomation.AI.Assistant`,
  #327), and any agent with the page editor's tools. A site that keeps a skill of the same name uses
  its own instead (`MishkaAutomation.Skills.live/2`).
  """

  @slug "editing-a-page"

  @skill_md """
  ---
  name: editing-a-page
  description: A person asks for a change of a page, a layout, an error page or a component they have open.
  ---
  1. Read it once with builder:document:read. Each element carries data-node-id. "texts" lists the words, each with its own node_id and the parent_id of the element they are in.
  2. Change only what was asked, and leave everything else as it is. Use the words the person gave. Write new words in the language of the page.
  3. Send every op in one builder:document:apply, in order, with a label that says the change in a few words. All ops land or none does.
  4. When it refuses, it names the op and why. Mend that op and send all of them again. An op that changes nothing, such as the words that are there already, is refused too: leave it out.

  The ops, each an object with its "kind". node_id is a data-node-id of your read, except where it says otherwise.
  - set_text: node_id, text. The node_id is one of "texts". An element's own is taken only while exactly one text is in it, at any depth.
  - set_attr: node_id, name, value. delete_attr: node_id, name. For a link's address the name is href, for a picture's words alt.
  - insert: template, with after or before: the node_id of the element or text the new part goes beside. The template is HEEx with one element at its root.
  - move: node_id, with after or before in the same way.
  - For a place inside an element with nothing to stand beside, an insert or a move names parent_id and index in place of after and before. The index counts the elements, texts, expressions and comments in the parent from 0, not the blank text between them. The parent_id "root" is the top of the document.
  - duplicate: node_id. delete: node_id. unwrap: node_id. wrap: node_id, tag. wrap_many: node_ids, tag.
  - set_style: node_id, bucket, prop, value. The bucket "base" is every screen, "tablet" and "mobile" those screens only, and "hover" under the pointer. The prop is a CSS property such as color. reset_styles: node_id, bucket.

  Rules
  - Make a new part look like the ones beside it: use their tags and classes. Do not bring a new framework, a script, a style tag or a colour the page does not use.
  - A card, a question or a row like the others is quickest as an insert that copies the markup of one of them with the new words.
  - Keep what is inside {...} and every :if, :for and phx- attribute as it is, unless the person asks about it.
  - Never invent an address, a phone number, a price, an opening hour, a name or a picture. When the wish needs one you do not have, ask for it, or leave that part out and say so.
  - The title, the address and the SEO of a page, its menu, its layout and other pages are not in this document. Say that when the wish is about them.
  - When a wish has two meanings that need different changes, change nothing and ask one short question.
  - When the wish is clear, do it. Do not ask to be allowed to.
  """

  @doc "Its name, as a step names it in its `skills`."
  @spec slug() :: String.t()
  def slug, do: @slug

  @doc "Its folder, as `MishkaAutomation.Skills.plugins/0` reads it."
  @spec skill() :: map()
  def skill,
    do: %{
      title: "Editing a page",
      category: "writing",
      files: [%{path: "SKILL.md", text: @skill_md}]
    }
end
