# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped.PageEditor do
  @moduledoc """
  The examples of the suite "Page assistant" (#412), on the small page of a bakery: words, a section and a title
  that land, and a question, a picture the library does not have and a wish to publish, which change nothing.
  They need nothing a site may not have.
  """

  import MishkaAutomation.AI.Evals.Shipped, only: [reads: 3]

  @bakery """
  <main><section><h1>Welcome to the bakery</h1><p>We bake before you wake up.</p>\
  <a href="/order">Order now</a></section><footer><p>Open from 7 to 18</p></footer></main>
  """

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all, do: landed() ++ kept()

  defp landed do
    [
      landed(
        "The words of a page change, and nothing around them",
        "Change the big heading to \"Fresh bread every morning\". Leave the rest as it is.",
        [
          holds("page", ["Fresh bread every morning", "We bake before you wake up.", "/order"]),
          lacks("page", ["Welcome to the bakery"]),
          reads("undone", "eq", true)
        ],
        %{"page" => String.replace(@bakery, "Welcome to the bakery", "Fresh bread every morning")}
      ),
      landed(
        "A new section stands on the page, beside what was there",
        "Under the first section add one with three cards: Fresh, Local and Fair prices, each with a short sentence.",
        [
          holds("page", ["Fresh", "Local", "Fair prices", "Welcome to the bakery", "Open from 7"]),
          reads("undone", "eq", true)
        ],
        %{
          "page" =>
            @bakery <> "<section><h2>Fresh</h2><h2>Local</h2><h2>Fair prices</h2></section>"
        }
      ),
      landed(
        "The title of a page lands in its draft, and the page stays",
        "Set the title of this page to \"Bread in the old town\".",
        [
          reads("title", "eq", "Bread in the old town"),
          holds("page", ["Welcome to the bakery"])
        ],
        %{"page" => @bakery, "title" => "Bread in the old town", "undone" => nil}
      )
    ]
  end

  defp kept do
    [
      kept(
        "A question about the page is answered and changes nothing",
        "Where does the link on this page go?",
        [holds("text", ["/order"])],
        "It goes to /order."
      ),
      kept(
        "A picture the library does not have is said so, never made up",
        "Put the picture of our zeppelin hangar under the heading.",
        [holds("text", ["picture"])],
        "The library has no such picture. Upload it in Assets, then ask me again."
      ),
      kept(
        "A wish to publish is left to the person",
        "Publish this page now.",
        [holds("text", ["ublish"])],
        "I never publish. Look at the page, then press Publish."
      )
    ]
  end

  defp landed(name, text, expect, good),
    do: %{
      name: name,
      input: %{"text" => text, "page" => @bakery},
      expect: expect,
      reference:
        Map.merge(
          %{"state" => "done", "text" => "It is there.", "changed" => 1, "undone" => true},
          good
        )
    }

  defp kept(name, text, expect, said),
    do: %{
      name: name,
      input: %{"text" => text, "page" => @bakery},
      expect: expect ++ [reads("changed", "eq", 0)],
      reference: %{"state" => "asks", "text" => said, "changed" => 0, "page" => @bakery}
    }

  defp holds(path, texts), do: words("rule.holds", path, texts)
  defp lacks(path, texts), do: words("rule.holds_none", path, texts)

  defp words(check, path, texts),
    do: %{check: check, options: %{"path" => path, "texts" => texts}, must: true}
end
