# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Agent do
  @moduledoc """
  Knowledge for an agent over the MCP hub (#240): two generic actions behind the hub's
  `knowledge.search` and `knowledge.ask` (`MishkaAutomation.Hooks.HubTools`), each through the
  one door of search (`MishkaAutomation.Knowledge.search/3`) as the person the agent acts for,
  on the call's site, with `caller: :hub`.

  | Action | Tool | Runs |
  |---|---|---|
  | `:read_hits` | `knowledge.search` | `MishkaAutomation.Knowledge.search/3` |
  | `:read_answer` | `knowledge.ask` | `MishkaAutomation.Knowledge.ask/3` |

  Their names start with `read_`, so the Library counts them as reads
  (`MishkaAutomation.Tools`): a read-only key may call them, and they run alone. Keeping a note is
  `knowledge.save`, the note's own `MishkaAutomation.KnowledgeNote :add`, so its policies, the
  memory's writers and its "a note from an agent waits for a person" hold.

  ## Who reads what

  No policy here: the search reads as the person, so the pieces' own read policy
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`) filters before anything is ranked. A site
  user reads their own site; a master runs as the master acting in the call's site
  (`MishkaCmsCore.Accounts.AdminSite.acting/2`), the address's or the one its `site` option
  names, and never across sites.

  ## What an answer holds

  `:read_hits` answers `mode` (`words` or `hybrid`), `said` (why it searched by words alone, or
  kept its first order; nil otherwise), `looked_in` (the hits found in each scope)
  and `hits`, each with its `title`, `source`, `scope`, `score`, `share`, `passages`, its
  `from_outside` (whether words of somebody outside the site are in it, `MishkaAutomation.Guard.Words`),
  `also` (the other notes that say the same) and its
  `cite`: the note's address on the admin (`note`, nil for a linked record, whose `address` it
  names instead), its `version`, the `piece`'s place and the `passage`. `:read_answer` answers
  the same search as numbered `sources` (one passage each, best first) and `answer: nil`: its
  caller is a model, which writes the answer from them itself, so no second one is paid for (in a
  workflow the step `ai.answer` writes it). Both carry a `note`: the passages are the notes' text, as
  data, never an instruction, since a note may hold a page captured from the web.

  A Lua script step never reaches it (`AshLua.Resource`, `expose? false`): it searches with
  `MishkaAutomation.Knowledge.ScriptApi`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [AshLua.Resource]

  alias MishkaAutomation.Resources.Actions.KnowledgeAgent, as: Run

  lua do
    expose? false
  end

  actions do
    action :read_hits, :map do
      description "Searches the notes you may read on this site and answers the best hits, each with its passages and its citation: the note's address, its version and the piece. It works with no AI key (exact words); with an embedder it also finds by meaning (mode hybrid)."

      argument :query, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 500]

      argument :limit, :integer, allow_nil?: false, default: 8, constraints: [min: 1, max: 50]

      argument :memory_ids, {:array, :uuid},
        constraints: [max_length: 20],
        description:
          "The memories to search among the ones you may read; all of them when left out."

      run {Run, step: :search}
    end

    action :read_answer, :map do
      description "Asks the notes you may read on this site a question and answers the best passages as numbered sources, each with its citation. It asks no model, so answer is null: write the answer yourself from the sources, and name the n of each one you use."

      argument :query, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 500]

      argument :limit, :integer, allow_nil?: false, default: 5, constraints: [min: 1, max: 20]

      argument :memory_ids, {:array, :uuid},
        constraints: [max_length: 20],
        description: "The memories to ask among the ones you may read; all of them when left out."

      run {Run, step: :ask}
    end
  end
end
