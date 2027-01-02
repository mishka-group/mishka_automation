# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.WorthTest do
  @moduledoc "Which captured pages say too little to keep (`MishkaAutomation.Knowledge.Worth`)."
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Worth

  alias MishkaAutomation.Knowledge.Worth

  defp text(text), do: %{type: :paragraph, text: text}

  test "only a short page is an error page or a sign-in page, a long text about one is a text" do
    long = text(String.duplicate("The desk reads each refund and signs it. ", 40))

    for {title, why} <- [{"404 Not Found", :error_page}, {"Sign in to the shop", :sign_in}] do
      assert Worth.doubt(title, [text("Go back to the first page of the shop.")]) == why
      assert Worth.doubt(title, [long]) == nil
    end
  end

  test "code or a table is never too short nor a list of links" do
    code = %{type: :code, text: "mix test", language: "sh"}

    assert Worth.doubt(nil, [code], 1.0) == nil
    assert Worth.doubt(nil, [text("See")], 0.0) == :short
    assert Worth.doubt("All our pages", [text("Mugs Cups Plates Bowls")], 1.0) == :links
  end

  test "every reason has its words" do
    for reason <- Worth.reasons(), do: assert(Worth.text(to_string(reason)) == Worth.text(reason))
  end
end
