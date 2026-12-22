# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher do
  @moduledoc """
  What adds facts to an item before its pieces are kept (`docs/knowledge.md`, "Enriching"): its
  summary, its language, and whether it looks private. The core's need no model: `lead_summary`
  keeps the first sentences, `language` reads the text's script and the site's language,
  `private_shapes` finds a key, a phone number or an email address. The AI part adds one that asks
  the site's model for the summary and the tags of a captured note, on the same event an extension
  adds its own, `"knowledge:enrichers"` (`MishkaAutomation.Plugins`):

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
  pieces and a context, and answers the facts, in the kind's order; an answer
  that is not a map of facts is dropped and told. A fact a person wrote (a note's summary, its
  tags) is theirs: the core's fill only what is empty.

  The context always holds `site_id`. While a note is captured
  (`MishkaAutomation.Knowledge.Capture`) it also holds `via: :capture`, the `actor` who captures,
  `by_itself` (a source captured it on its schedule) and `again` (the capture's job stopped once
  and runs again). An enricher that costs something runs only then: a linked record, a note
  written by hand and everything indexed again come with no `via`.

  Three more facts say how the others came to be, for the sentences of a capture's steps; each may
  be left out:

    * `summary_by`: `:first_lines` or `:model`; nothing when a person or a plugin wrote it;
    * `tags_by`: `:model` when a model was asked for them;
    * `why`: why the model's were not used: `:private` (the text looks private, so it was not
      sent), `:late` (no answer in time), `:again` (it was asked before the job stopped) or a
      sentence.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Plugins

  @typedoc "What an item's enrichers know about it."
  @type facts :: %{
          required(:title) => String.t() | nil,
          required(:summary) => String.t() | nil,
          required(:language) => String.t() | nil,
          required(:tags) => [String.t()],
          required(:private) => [atom()],
          optional(:summary_by) => :first_lines | :model,
          optional(:tags_by) => :model,
          optional(:why) => :private | :late | :again | String.t()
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

  @doc """
  The words of `pieces` in order, each piece's own: what two neighbours share is said once, and the
  headings above a run of pieces once, before it.

      iex> MishkaAutomation.Knowledge.Enricher.text([
      ...>   %{text: "They take 14 days.", overlap: 0, heading_path: ["Refunds"]},
      ...>   %{text: "14 days. Ask the desk.", overlap: 9, heading_path: ["Refunds"]}
      ...> ])
      "Refunds\\n\\nThey take 14 days.\\n\\nAsk the desk."
  """
  @spec text([map()]) :: String.t()
  def text(pieces) do
    pieces
    |> Enum.chunk_by(& &1[:heading_path])
    |> Enum.flat_map(fn [first | _rest] = section ->
      List.wrap(first[:heading_path]) ++ Enum.map(section, &own/1)
    end)
    |> Enum.join("\n\n")
  end

  @doc "The words of one piece that are not the end of the piece before it."
  @spec own(map()) :: String.t()
  def own(%{text: text, overlap: overlap}), do: String.slice(text, overlap..-1//1)
  def own(%{text: text}), do: text
end
