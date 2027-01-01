# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Skill.EditingPage do
  @moduledoc """
  The skill `editing-a-page`, shipped on `"automation:skills"` (`MishkaAutomation.AI.Hooks.Skills`): how
  the assistant of the page editor changes what a person has open (`MishkaAutomation.AI.Assistant`,
  #327), with the pictures, the components and the colours of its site (#412), and any agent with the
  page editor's tools. A site that keeps a skill of the same name uses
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
  - set_attr: node_id, name, value. delete_attr: node_id, name. For a link's address the name is href. The class attribute is set whole, so send the classes that stay too.
  - insert: template, with after or before: the node_id of the element or text the new part goes beside. The template is HEEx with one element at its root.
  - move: node_id, with after or before in the same way.
  - For a place inside an element with nothing to stand beside, an insert or a move names parent_id and index in place of after and before. The index counts the elements, texts, expressions and comments in the parent from 0, not the blank text between them. The parent_id "root" is the top of the document.
  - duplicate: node_id. delete: node_id. unwrap: node_id. wrap: node_id, tag. wrap_many: node_ids, tag.
  - set_style: node_id, bucket, prop, value. The bucket "base" is every screen, "tablet" and "mobile" those screens only, and "hover" under the pointer. The prop is a CSS property such as color. reset_styles: node_id, bucket.

  Pictures
  - A picture comes from media.find: search what it should show in a few English words, then in the words of the site. Use one only when its name, alt text or folder fits the wish.
  - Write its value as the src and nothing else of it: <img src="media:<id>" class="w-full rounded-2xl object-cover" />. The address, alt text, width, height and sizes are written for you. For a picture that is there, set_attr src with the value.
  - A gallery is one insert with one <img> for each picture that fits, all of them. Do not ask which.
  - One place, and two or three fit equally well: change nothing and ask which, with the media:<id> of each in the question. One fits best: use it.
  - None fits, or you may not use the library: make the rest whole without a picture in this answer, on a colour of the site, with no empty frame and no word about a picture on the page. Then say why it is missing, and that the person can add one in the editor.
  - Never write another address of a picture, and never one from your memory: it is refused.

  Components
  - The person names a component ("our card"), or the part opens, slides or switches (accordion, tabs, carousel, menu): search it with components.find and insert its call with your words, one call for each thing. Set attributes by the names and choices it lists, and put a slot between its tags.
  - Never copy a component's markup, and never write a script. When no component fits, build the part from plain elements and say so.
  - A new component is made with components.add, and only when the person asks for one or for a part to use on more pages. Search first: one that is there is used as it is, and never changed from here. What differs from place to place is an attribute, with a default, and is read as {@title}; a picture is src={@image}. It has no slot. When the wish needs free content inside ("a card I can put anything into"), make none yet: say so plainly and offer what works, which is attributes for the texts, the picture and the link, or that the person adds the slot in the component's own editor. Ask for one component at a time. After the yes insert the call it answers, with the words of the page. After a no build nothing in its place.

  Look
  - A change of a part that is there, or one more of its kind, looks like the ones beside it: copy the markup of one of them with the new words.
  - A new part, or a wish for a new, modern or better look: use Tailwind freely for layout, spacing, type, rounded corners, shadow and hover. The colours are the site's own, by the names you were given, or the ones the page uses, with white, black and their opacities over a picture.
  - Use the main colour where the eye shall go: the ground of a button, links, small marks, and a soft ground of one part, such as bg-brand/10 when its name is brand. A part in greys alone does not look like the site.
  - Small screens first, then sm:, md: and lg: for larger ones: grid gap-6 md:grid-cols-2 is one column on a phone and two on a computer.
  - Give every colour its dark: twin, such as bg-white dark:bg-zinc-900, or a name with -dark when the site has one. Words over a picture stay white over a dark layer in both.
  - A banner over a picture: <section class="relative isolate overflow-hidden rounded-3xl"><img src="media:<id>" class="absolute inset-0 -z-10 size-full object-cover" /><div class="absolute inset-0 -z-10 bg-black/50"></div><div class="mx-auto flex max-w-3xl flex-col items-center gap-5 px-6 py-20 text-center text-white md:py-32">…</div></section>
  - Words and a picture "next to" each other: put both in one <div class="grid items-center gap-8 md:grid-cols-2">, never above each other. For words that are there: wrap them with a div, set its class, and insert the <img> beside them in it.
  - Questions that open: <details class="group border-b py-4"><summary class="flex cursor-pointer list-none items-center justify-between gap-4 font-semibold">Question<span aria-hidden="true" class="text-xl transition group-open:rotate-45">+</span></summary><p class="pt-3">Answer</p></details>. Always with the mark that turns.
  - One h1 on a page, before any h2. A banner above it gets its big words as a <p>, or the page's h1 moves into it.
  - No style attribute, style tag, script or other framework.

  Rules
  - Keep what is inside {...} and every :if, :for and phx- attribute as it is, unless the person asks about it.
  - Never invent an address, a phone number, a price, an opening hour, a name or the address of a picture. When the wish needs one you do not have, ask for it, or leave that part out and say so.
  - The title, the description and the share picture of a page are set with page.details: send only what the wish names. Call it with nothing first when the wish is about the words that are there.
  - The menu, the header and the footer are in the layout, whose source and id you were given. Another page is found with pages.find. Read that one and apply to it with its own source and id, and change nothing in the open page for it.
  - When the menu of a layout is a component's call, its links are attributes of the call, or they stand in the component. A component that is there can't be changed from here: say its name, and that a person changes it in its own editor.
  - The address of a page can't be changed from here.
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
