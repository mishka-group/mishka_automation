# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EnrichersTest do
  @moduledoc """
  The core enrichers as a kind (`MishkaAutomation.Knowledge.Enricher`, #231): `language` reads
  the letters, then the site, and the kind runs every enricher in order. `private_shapes` and
  `lead_summary` have their own files.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Knowledge.Enricher
  alias MishkaAutomation.Knowledge.Enricher.Language

  @facts %{title: nil, summary: nil, language: nil, tags: [], private: []}

  test "language reads Arabic and Hebrew letters, else the site's first language, and keeps a named one" do
    assert Language.enrich(@facts, [%{text: "سياسة الاسترداد"}], %{site_language: "en"}).language ==
             "ar"

    assert Language.enrich(@facts, [%{text: "מדיניות החזרים"}], %{site_language: "en"}).language ==
             "he"

    assert Language.enrich(@facts, [%{text: "Refund policy"}], %{site_language: "pt-BR"}).language ==
             "pt-BR"

    assert Language.enrich(%{@facts | language: "fr"}, [%{text: "سياسة"}], %{}).language == "fr"
  end

  test "the kind runs every enricher in order" do
    facts =
      Enricher.run(
        @facts,
        [%{text: "Refunds take 14 days. Write to desk@shop.example", overlap: 0}],
        %{site_language: "en"}
      )

    assert facts.summary == "Refunds take 14 days. Write to desk@shop.example"
    assert facts.language == "en"
    assert facts.private == [:email]
  end
end
