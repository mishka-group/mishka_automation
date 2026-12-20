# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeParserCase do
  @moduledoc """
  The contract of a Knowledge parser (`MishkaAutomation.Knowledge.Parser`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.OrgParserTest do
        use MishkaAutomation.Test.KnowledgeParserCase, module: MyExtension.Knowledge.OrgParser
      end

  It checks that the parser names itself and its media types, then reads a spread of inputs (a
  small text, an empty one, a long one, text in Arabic and Hebrew letters, broken bytes) and
  checks each answer: `{:ok, %{title, language, blocks}}` whose every block is of a known shape,
  or `{:error, sentence}`, never a raise, and with no database query, since the index job runs
  it inside its transaction.

  Give `samples:` to read the parser's own format as well, each `{binary, expected}` where
  `expected` is a list of block types it must answer in that order:

      use MishkaAutomation.Test.KnowledgeParserCase,
        module: MyExtension.Knowledge.OrgParser,
        samples: [{"* Refunds\\nWithin 14 days.", [:heading, :paragraph]}]
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)
    samples = Keyword.get(opts, :samples, [])

    quote do
      @parser unquote(module)
      @samples unquote(Macro.escape(samples))

      test "#{inspect(@parser)} names itself and its media types" do
        unquote(__MODULE__).check_names!(@parser)
      end

      test "#{inspect(@parser)} answers blocks or a sentence for any input" do
        unquote(__MODULE__).check_inputs!(@parser)
      end

      if @samples != [] do
        test "#{inspect(@parser)} reads its samples" do
          unquote(__MODULE__).check_samples!(@parser, @samples)
        end
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.Parser

  @inputs [
    "Refunds take 14 days.",
    "",
    "   \n\n  ",
    "سياسة الاسترداد: أربعة عشر يوما.",
    "מדיניות החזרים: ארבעה עשר ימים.",
    <<0xFF, 0xFE, 0x00>>
  ]

  @doc false
  def check_names!(parser) do
    info = parser.info()
    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)

    media_types = MishkaAutomation.Plugins.values(parser).media_types

    assert media_types != [] and
             Enum.all?(media_types, &(is_binary(&1) and String.contains?(&1, "/")))
  end

  @doc false
  def check_inputs!(parser) do
    long = String.duplicate("A line of words for a long text. ", 5_000)

    {_answers, queries} =
      MishkaAutomation.Test.Case.queries(fn ->
        for input <- [long | @inputs], do: answer!(parser, input)
      end)

    assert queries == [], "a parser runs inside the index job's transaction and reads no database"
  end

  @doc false
  def check_samples!(parser, samples) do
    for {binary, expected} <- samples do
      assert {:ok, %{blocks: blocks}} = answer!(parser, binary)
      assert Enum.map(blocks, & &1.type) == expected
    end
  end

  defp answer!(parser, input) do
    case parser.parse(input, %{}) do
      {:ok, %{blocks: blocks} = parsed} = answer when is_list(blocks) ->
        refute Enum.any?(blocks, &(Parser.shape(&1) == :error)),
               "#{inspect(parser)} answered a block of an unknown shape for #{inspect(input)}"

        assert text_or_nil?(parsed[:title]),
               "#{inspect(parser)} answered a title that is not text"

        assert text_or_nil?(parsed[:language]),
               "#{inspect(parser)} answered a language that is not text"

        answer

      {:error, sentence} = answer ->
        assert is_binary(sentence) and sentence != ""
        answer

      other ->
        flunk("#{inspect(parser)} answered #{inspect(other)} for #{inspect(input)}")
    end
  end

  defp text_or_nil?(nil), do: true
  defp text_or_nil?(text), do: is_binary(text)
end
