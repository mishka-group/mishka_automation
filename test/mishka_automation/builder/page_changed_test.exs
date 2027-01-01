# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageChangedTest do
  @moduledoc "What the assistant's edits did to a page, in sentences (`PageChanged`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.PageChanged

  @page %{
    heex: """
    <section data-node-id="n1" class="a"><div data-node-id="n2" class="b"><h2 data-node-id="n3" class="c">Sale</h2></div></section>
    <p data-node-id="n4" class="d">Hours</p>
    """,
    texts: []
  }

  defp look(id), do: %{"kind" => "set_attr", "node_id" => id, "name" => "class", "value" => "new"}
  defp told(ops), do: for({sentence, _part} <- PageChanged.lines(ops, @page, @page), do: sentence)

  test "a new look of a part and of what is in it is one sentence, about the part" do
    style = %{"kind" => "set_style", "node_id" => "n3", "bucket" => "base", "prop" => "color"}

    assert [{sentence, %{"element" => "n1"}}] =
             PageChanged.lines([look("n2"), style, look("n1")], @page, @page)

    assert sentence =~ "Changed the look of the section"
  end

  test "an added part is the part, not the box in it that holds all its words" do
    banner = ~s(<section><i></i><div><p>Sale</p></div></section>)
    op = %{"kind" => "insert", "index" => 0, "template" => banner}

    heex =
      ~s(<section data-node-id="n9"><i data-node-id="n8"></i><div data-node-id="n5"><p data-node-id="n6">Sale</p></div></section>)

    assert [{sentence, %{"element" => "n9"}}] =
             PageChanged.lines([op], @page, %{@page | heex: heex <> @page.heex})

    assert sentence =~ "before the section"
  end

  test "parts beside each other have a sentence each, and another edit inside keeps its own" do
    link = %{"kind" => "set_attr", "node_id" => "n3", "name" => "id", "value" => "sale"}

    assert [_section, _paragraph, ~s(Set "id" of the heading "Sale".)] =
             told([look("n1"), look("n4"), link])
  end
end
