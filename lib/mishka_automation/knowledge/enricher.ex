# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher do
  @moduledoc """
  What adds facts to an item before its pieces are kept (`docs/knowledge.md`, "Enriching"): its
  summary, its language, and whether it looks private. The core's need no model: `lead_summary`
  keeps the first sentences, `language` reads the text's script and the site's language,
  `private_shapes` finds a key, a phone number or an email address. With the AI step a model's
  enricher writes the summary and the tags on the same event, `"knowledge:enrichers"`
  (`MishkaAutomation.Plugins`):

      defmodule MyExtension.Knowledge.Glossary do
        use MishkaAutomation.Knowledge.Enricher,
          key: "my_extension.glossary",
          label: "Glossary words",
          summary: "Tags a text with the shop's glossary words it uses."

        @impl true
        def enrich(facts, pieces, _context) do
          words = MyExtension.Glossary.found(Enum.map_join(pieces, " ", & &1.text))
          %{facts | tags: Enum.uniq(facts.tags ++ words)}
        end
      end

  Each is handed the facts so far (`%{title:, summary:, language:, tags:, private: []}`), the
  pieces and `%{site_id:}`, and answers the facts, in the kind's order; an answer
  that is not a map of facts is dropped and told. A fact a person wrote (a note's summary, its
  tags) is theirs: the core's fill only what is empty.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Plugins

  @typedoc "What an item's enrichers know about it."
  @type facts :: %{
          title: String.t() | nil,
          summary: String.t() | nil,
          language: String.t() | nil,
          tags: [String.t()],
          private: [atom()]
        }

  guardedstruct do
    callback :enrich, [facts :: facts(), pieces :: [map()], context :: map()], facts(),
      doc: "Answers the facts with what it adds."
  end

  @doc "The facts of an item after every enricher, from `facts`."
  @spec run(facts(), [map()], map()) :: facts()
  def run(facts, pieces, context) do
    Enum.reduce(Plugins.all(:knowledge_enrichers), facts, fn enricher, facts ->
      case enricher.enrich(facts, pieces, context) do
        %{title: _, summary: _, language: _, tags: tags, private: private} = next
        when is_list(tags) and is_list(private) ->
          next

        _other ->
          Parser.dropped(enricher, :facts)
          facts
      end
    end)
  end
end
