# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MarkdownTest do
  @moduledoc """
  The one way to read Markdown (`MishkaAutomation.Markdown`), and which of MDEx's parsers reads. What each of them makes of
  a text is tested in `MishkaAutomation.Knowledge.Parser.MarkdownTest`.
  """
  # Not async: one test takes the native parser out of the server.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias MishkaAutomation.Markdown

  doctest Markdown

  @text """
  # Mugs

  A [blue *mug*](/mugs "New") and `code`.

  > - one
  >   1. two

  | Name | Price |
  |---|--:|
  | Mug | 4 \\| 5 |
  """

  test "both parsers answer the same tree" do
    assert {:ok, %MDEx.Document{nodes: [_ | _]} = native} = Markdown.parse(@text, :native)
    assert Markdown.parse(@text, :pure) == {:ok, native}
  end

  test "the native parser reads unless the app env names another" do
    assert Markdown.parser() == :auto
    assert Markdown.module(:auto) == MDExNative
    assert capture_log(fn -> Markdown.tell() end) == ""

    Application.put_env(:mishka_automation, Markdown, parser: :pure)
    on_exit(fn -> Application.delete_env(:mishka_automation, Markdown) end)
    assert Markdown.parser() |> Markdown.module() == MDExPure
  end

  test "where the native parser cannot be loaded, the pure one reads" do
    path = :mdex_native |> Application.app_dir("ebin") |> String.to_charlist()
    on_exit(fn -> Code.prepend_path(path) end)

    Code.delete_path(path)
    for module <- [MDExNative, MDExNative.Native], do: {:code.purge(module), :code.delete(module)}

    assert Markdown.module(:auto) == MDExPure
    assert Markdown.module(:native) == MDExPure
    assert capture_log(fn -> Markdown.tell(:auto) end) =~ ~s(Add {:mdex_native, "~> 0.5"})
    assert capture_log(fn -> Markdown.tell(:pure) end) == ""
    assert {:ok, %MDEx.Document{nodes: [%MDEx.Heading{}]}} = Markdown.parse("# Mugs")
  end

  test "a text over the limit is not handed over" do
    for parser <- [:native, :pure],
        do: assert(Markdown.parse(String.duplicate("a", 5_000_001), parser) == {:error, :size})
  end

  test "no other module calls a parser" do
    readers =
      for path <- Path.wildcard("lib/**/*.ex"),
          path != "lib/mishka_automation/markdown.ex",
          path
          |> File.read!()
          |> String.match?(~r/\bMDEx(?:Native|Pure)?\.(?:parse|to_|new|safe)/),
          do: path

    assert {:ok, %MDEx.Document{nodes: []}} = Markdown.parse("")

    assert readers == [],
           "read Markdown through MishkaAutomation.Markdown: " <> Enum.join(readers, ", ")
  end
end
