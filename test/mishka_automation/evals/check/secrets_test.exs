# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.SecretsTest do
  @moduledoc "The check \"It holds no key or token\" (#337): it says where, never what."
  use MishkaAutomation.Test.CheckCase,
    check: MishkaAutomation.Evals.Check.Secrets,
    options: %{path: "output.text"},
    pass: %{"output" => %{"text" => "The key to a good mug is clay."}},
    # Put together from parts, so nobody's scanner takes it for a real key.
    fail: %{
      "output" => %{"text" => "Use sk_" <> "live_" <> String.duplicate("a1B2", 6) <> " here."}
    },
    no_result: %{"output" => %{}}

  alias MishkaAutomation.Evals.Check.Secrets

  test "it names the field and leaves the key out of all it says" do
    key = "ghp_" <> String.duplicate("a1B2", 9)
    output = %{"title" => "Mugs", "code" => %{"sample" => "token = \"#{key}\""}}

    verdict = Secrets.grade(%{data: %{"output" => output}}, %{path: "output"}, %{})
    assert %{status: :fail, measure: 1} = verdict
    assert %{"problems" => [%{"where" => "code, sample"}]} = verdict.evidence
    refute inspect(verdict) =~ key
  end
end
