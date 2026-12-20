# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher.Language do
  @moduledoc """
  The core enricher `language`: an item with no language gets the one its script says (Arabic
  letters are Arabic, `MishkaAutomation.Knowledge.Language.of_script/1`), else the site's first
  language. A language a person or a page named is kept. The language picks the words' stemming
  (`MishkaAutomation.Knowledge.Language.search_config/1`).
  """
  use MishkaAutomation.Knowledge.Enricher,
    key: "language",
    label: "Language",
    summary: "Reads a text's language from its letters and the site's language."

  alias MishkaAutomation.Knowledge.Language
  alias MishkaCmsCore.Runtime.Languages

  @impl true
  def enrich(%{language: language} = facts, pieces, context) when language in [nil, ""] do
    text = Enum.map_join(Enum.take(pieces, 3), " ", & &1.text)
    %{facts | language: Language.of_script(text) || site_language(context)}
  end

  def enrich(facts, _pieces, _context), do: facts

  defp site_language(%{site_language: language}) when is_binary(language), do: language
  defp site_language(context), do: Languages.primary(context[:site_id])
end
