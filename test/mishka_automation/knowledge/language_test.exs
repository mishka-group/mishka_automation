# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LanguageTest do
  @moduledoc "A text's language and its search configuration (#231)."
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Language

  alias MishkaAutomation.Knowledge.Language

  test "most letters decide: a Latin brand name in an Arabic text keeps it Arabic" do
    assert Language.of_script("سياسة الاسترداد لمتجر Mishka") == "ar"
    assert Language.of_script("Refund policy, سياسة") == nil
    assert Language.of_script("") == nil
  end

  test "every language Postgres stems has its configuration, the rest are simple" do
    assert Language.search_config("ar") == "arabic"
    assert Language.search_config("pt_BR") == "portuguese"
    assert Language.search_config("ja") == "simple"
  end
end
