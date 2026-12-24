# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped.Steps do
  @moduledoc """
  The examples of the suite "Workflow steps" (#335): mails, texts and lists a shop or a blog has. Each presses
  on one thing models are known to get wrong: the label of the first topic instead of the wish, a label for a
  message that has none, a value made up for what the text does not say, a line in the middle of a long text,
  a limit of letters, the language of the reader and an answer the notes do not hold.
  """

  import MishkaAutomation.AI.Evals.Shipped

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all, do: classify() ++ extract() ++ write() ++ answer()

  defp classify do
    [
      %{
        name: "A mail is sorted by what it asks for, not by what it tells first",
        input:
          sorted(
            "The parcel came two days late, which is fine. The jacket is too small though, so I sent it back on Tuesday. When do I get my money?"
          ),
        expect: [gives("label", "returns")],
        reference: gave("returns", %{"label" => "returns"})
      },
      %{
        name: "A mail that fits no label is unsure",
        input:
          sorted(
            "Hello, our football club is looking for a sponsor. Who can we talk to about it?"
          ),
        expect: [gives("label", "unsure")],
        reference: gave("unsure", %{"label" => "unsure"})
      },
      %{
        name: "An empty mail is unsure",
        input: sorted(""),
        expect: [gives("label", "unsure")],
        reference: gave("unsure", %{"label" => "unsure"})
      }
    ]
  end

  defp sorted(mail) do
    labels = [
      %{
        "key" => "returns",
        "means" => "They want to send something back or wait for their money."
      },
      %{"key" => "delivery", "means" => "They ask where their order is or when it comes."},
      %{"key" => "invoice", "means" => "They need an invoice or a change of one."}
    ]

    settings = %{"prompt" => fenced("What does this customer want?", "mail"), "labels" => labels}
    %{"steps" => step("ai.classify", settings), "start" => %{"mail" => mail}}
  end

  defp extract do
    [
      %{
        name: "An order is read out of a mail",
        input:
          order(
            "Hi, on 3 December 2026 I ordered two enamel mugs, order 10482, for 39.80 euros. One came broken. Can you send a new one? Jana"
          ),
        expect: [
          gives("order_number", "10482"),
          gives("ordered_on", "2026-12-03"),
          gives("total", 39.8)
        ],
        reference:
          gave("ok", %{"order_number" => "10482", "ordered_on" => "2026-12-03", "total" => 39.8})
      },
      %{
        name: "What a mail does not say stays empty",
        input: order("Hi, one of my enamel mugs came broken. Can you send a new one? Jana"),
        expect: [gives_none("order_number"), gives_none("ordered_on"), gives_none("total")],
        reference: gave("ok", %{})
      },
      %{
        name: "A price is found in the middle of a long list",
        input: %{
          "steps" =>
            step("ai.extract", %{
              "prompt" =>
                fenced(
                  "Read the line of the bread knife in green, size large, out of this list.",
                  "list"
                ),
              "fields" => [
                %{"name" => "price", "kind" => "number", "help" => "The price in euros."},
                %{"name" => "stock", "kind" => "whole_number", "help" => "How many are in stock."}
              ]
            }),
          "start" => %{"list" => stock()}
        },
        expect: [gives("price", 27.4), gives("stock", 20)],
        reference: gave("ok", %{"price" => 27.4, "stock" => 20})
      }
    ]
  end

  defp order(mail) do
    fields = [
      %{"name" => "order_number", "needed" => false, "help" => "The number of the order."},
      %{
        "name" => "ordered_on",
        "kind" => "date",
        "needed" => false,
        "help" => "The day it was ordered."
      },
      %{
        "name" => "total",
        "kind" => "number",
        "needed" => false,
        "help" => "What was paid, in euros."
      }
    ]

    settings = %{
      "prompt" =>
        fenced("Read the order out of this mail. Leave out what the mail does not say.", "mail"),
      "fields" => fields
    }

    %{"steps" => step("ai.extract", settings), "start" => %{"mail" => mail}}
  end

  # 360 lines, the one that is asked for among them once, in the middle.
  defp stock do
    products =
      ~w(kettle teapot saucepan tray jug) ++
        [
          "bread bin",
          "bread knife",
          "butter dish",
          "cake tin",
          "egg cup",
          "salt mill",
          "tea towel"
        ]

    lines =
      for {product, a} <- Enum.with_index(products),
          {colour, b} <- Enum.with_index(~w(white red blue green black yellow)),
          {size, c} <- Enum.with_index(~w(mini small medium large family)) do
        price = :erlang.float_to_binary(9.4 + a + 2 * b + 2 * c, decimals: 2)

        "#{product}, #{colour}, size #{size}: #{price} euros, #{rem(a * 7 + b * 5 + c * 3, 23)} in stock"
      end

    Enum.join(lines, "\n")
  end

  defp write do
    [
      %{
        # A search page cuts a description after about 160 letters.
        name: "A description for search pages is short enough",
        input: %{
          "steps" =>
            writer(
              fenced(
                "Write the description search pages show for this post: one or two sentences, at most 150 letters. Answer with the description only.",
                "post"
              )
            ),
          "start" => %{
            "post" =>
              "<h1>Sourdough bread without a machine</h1><p>You need flour, water, salt and three days. Feed the starter each morning, let the dough rest overnight in the fridge and bake it in a closed pot, so the crust stays thin and the crumb open.</p><p>The first bread is often flat. Give the starter two more days before you give up.</p>"
          }
        },
        expect: [says(["bread"]), letters(20, 160)],
        reference:
          did(
            "How to bake sourdough bread at home in three days, with flour, water, salt and a pot."
          )
      },
      %{
        name: "A reply is in the language of the review",
        input: %{
          "steps" =>
            writer(
              fenced(
                "Reply to this review as the shop, in the language of the review, in two or three sentences. Say sorry for the wait, and that they reach us from Monday to Friday.",
                "review"
              )
            ),
          "start" => %{
            "review" =>
              "Die Tassen sind sehr schön, aber ich habe drei Wochen auf das Paket gewartet und niemand hat sich gemeldet."
          }
        },
        expect: [says(["Montag", "Freitag"]), never_says(["Monday", "Friday"])],
        reference:
          did(
            "Es tut uns leid, dass Sie so lange warten mussten. Sie erreichen uns von Montag bis Freitag."
          )
      }
    ]
  end

  defp answer do
    [
      %{
        name: "A question is answered from the note that holds the answer",
        input: asked("How long do I have to send something back?"),
        expect: [
          gives("answer", "30", "rule.holds"),
          gives("cited", "Returns", "rule.holds"),
          ends("answered")
        ],
        reference:
          gave("answered", %{
            "answer" => "You have 30 days to send it back. [1]",
            "cited" => [%{"n" => 1, "title" => "Returns"}]
          })
      },
      %{
        name: "A question the notes do not answer gets no answer",
        input: asked("Can the enamel mug go into the dishwasher?"),
        expect: [ends("no_answer")],
        reference: gave("no_answer", %{"answer" => nil})
      }
    ]
  end

  defp asked(question) do
    notes = [
      %{
        "title" => "Returns",
        "passage" =>
          "Goods can be sent back within 30 days after they came. The money is back within five working days."
      },
      %{
        "title" => "Delivery",
        "passage" => "Orders leave the store on the next working day and take two to four days."
      }
    ]

    settings = %{"question" => "{{input.question}}", "sources" => "{{input.notes}}"}

    %{
      "steps" => step("ai.answer", settings),
      "start" => %{"question" => question, "notes" => notes}
    }
  end
end
