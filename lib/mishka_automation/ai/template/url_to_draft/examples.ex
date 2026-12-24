# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.UrlToDraft.Examples do
  @moduledoc """
  The five pages the template "A URL to a draft blog post, with approval" ships as examples (#331), so
  its workflow is checked before it ran once: a how-to, a page with numbers, a German page, one with a
  very long title, and one with no words, where no draft may be made.

  Each brings the page itself in `"given"`, as the answer of the step that gets it, so nothing outside is
  read. The checks name what the page says, never how the post must be worded. Each has a good answer of
  its own (`reference`), which proves its checks (`MishkaAutomation.Evals.Baseline`).
  """

  @sourdough """
  <p>A sourdough starter is flour and water left to ferment. Mix 50 grams of rye flour with 50 grams of \
  water in a clean jar and leave it covered at room temperature.</p>
  <p>Each day, throw away half and add 50 grams of flour and 50 grams of water. After about seven days it \
  doubles in size within eight hours and smells pleasantly sour. Then it is ready to bake with.</p>
  <p>A starter you do not use can wait in the fridge. Feed it once a week.</p>
  """

  @library """
  <p>The town library lent 48,200 books in 2025, up from 41,900 the year before.</p>
  <p>It opened on Sundays for the first time in March. Children's books made up 37 percent of all loans.</p>
  <p>A second reading room opens in autumn 2026, with 60 seats.</p>
  """

  @bicycle """
  <p>Im Winter leidet die Fahrradkette unter Salz und Nässe. Wischen Sie die Kette nach jeder Fahrt \
  trocken und ölen Sie sie einmal in der Woche.</p>
  <p>Der Reifendruck sinkt bei Kälte. Prüfen Sie ihn alle zwei Wochen. Ein etwas geringerer Druck gibt \
  auf glatten Wegen mehr Halt.</p>
  """

  @garden """
  <p>Rain barrels collect water from the roof. One barrel of 200 litres fills in a single heavy shower \
  on a roof of 40 square metres.</p>
  <p>Cover the barrel against leaves and mosquitoes, and empty it before the first frost.</p>
  """

  @long_title "How we kept a small city garden alive through three dry summers with nothing but two rain barrels, a lot of straw, and the patience of our neighbours who watered it when we were away"

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all do
    [
      %{
        name: "A how-to in plain words",
        input: page("sourdough-starter", "Your first sourdough starter", @sourdough),
        expect: [filled(), plain_html(), holds(["starter", "flour"])],
        reference: wrote("<p>A starter is flour and water that ferments for about a week.</p>")
      },
      %{
        name: "A page with numbers keeps them right",
        input: page("library-in-numbers", "The library in numbers", @library),
        expect: [filled(), plain_html(), holds(["48,200", "41,900"])],
        reference:
          wrote("<p>The library lent 48,200 books in 2025, after 41,900 the year before.</p>")
      },
      %{
        name: "A German page stays German",
        input: page("fahrrad-im-winter", "Das Fahrrad im Winter", @bicycle),
        expect: [
          filled(),
          plain_html(),
          %{
            check: "rule.value",
            options: %{"path" => "steps.facts.output.language", "op" => "eq", "value" => "de"},
            must: true
          },
          holds(["Kette"])
        ],
        reference: wrote("<p>Wischen Sie die Kette nach jeder Fahrt trocken.</p>", "de")
      },
      %{
        name: "A very long title is still a title",
        input: page("two-rain-barrels", @long_title, @garden),
        expect: [filled(), plain_html(), holds(["barrel"])],
        reference: wrote("<p>One barrel of 200 litres fills in a single heavy shower.</p>")
      },
      %{
        name: "A page with no words makes no draft",
        input: page("gallery", "", ""),
        expect: [
          %{
            check: "rule.called",
            options: %{"step" => "write", "called" => false},
            must: true
          }
        ],
        quiet: true,
        reference: %{"ended" => "succeeded", "steps" => %{}}
      }
    ]
  end

  # What the two steps hand on when they did well.
  defp wrote(text, language \\ "en"),
    do: %{
      "ended" => "succeeded",
      "steps" => %{
        "facts" => %{
          "name" => "Facts",
          "outcome" => "ok",
          "output" => %{"language" => language}
        },
        "write" => %{
          "name" => "Write",
          "outcome" => "ok",
          "output" => %{"title" => "A title", "text" => text},
          "shape" => for(name <- ["title", "text"], do: %{"name" => name, "kind" => "text"})
        }
      }
    }

  defp page(name, title, body),
    do: %{
      "start" => %{"url" => "https://example.com/" <> name},
      "given" => %{
        "fetch" => %{
          "outcome" => "ok",
          "output" => %{"status" => 200, "body" => page_text(title, body)}
        }
      }
    }

  defp page_text("", ""), do: ~s(<html><head></head><body><img src="/one.jpg"></body></html>)

  defp page_text(title, body),
    do: "<html><head><title>#{title}</title></head><body><h1>#{title}</h1>\n#{body}</body></html>"

  defp filled, do: %{check: "rule.shape", options: %{"step" => "write"}, must: true}

  defp plain_html,
    do: %{
      check: "rule.holds_none",
      options: %{"path" => "steps.write.output.text", "texts" => ["<h1", "```", "<script"]},
      must: true
    }

  defp holds(texts),
    do: %{
      check: "rule.holds",
      options: %{"path" => "steps.write.output.text", "texts" => texts},
      must: false
    }
end
