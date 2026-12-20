# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher.LeadSummaryTest do
  @moduledoc "`lead_summary` (#231): the first sentences up to 300 characters, a person's own summary kept."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Enricher.LeadSummary

  alias MishkaAutomation.Knowledge.Enricher.LeadSummary

  @facts %{title: nil, summary: nil, language: nil, tags: [], private: []}

  test "lead_summary keeps the first sentences up to 300 characters, and a person's summary wins" do
    long = Enum.map_join(1..40, " ", &"Sentence #{&1} is here.")
    %{summary: summary} = LeadSummary.enrich(@facts, [%{text: long, overlap: 0}], %{})
    assert String.length(summary) <= 300 and String.starts_with?(summary, "Sentence 1 is here.")
    assert String.ends_with?(summary, ".")

    one = String.duplicate("word ", 200)
    assert String.ends_with?(LeadSummary.lead(one), "…")

    assert LeadSummary.enrich(%{@facts | summary: "Mine."}, [%{text: long}], %{}).summary ==
             "Mine."
  end
end
