# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeOutputTest.Http do
  @moduledoc "An HTTP step hands on the server's answer."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Http,
    output: %{"status" => 200, "headers" => %{"content-type" => "text/html"}, "body" => "<p>"}
end

defmodule MishkaAutomation.StepTypeOutputTest.HealthCheck do
  @moduledoc "A health check hands on the answer and what was wrong with it."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.HealthCheck,
    output: %{"status" => 503, "reason" => "The server answered 503.", "latency_ms" => 40}
end

defmodule MishkaAutomation.StepTypeOutputTest.Condition do
  @moduledoc "A condition hands on whether its rules held."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Condition,
    output: %{"holds" => true}
end

defmodule MishkaAutomation.StepTypeOutputTest.Approval do
  @moduledoc "An approval hands on the person's answer, or that nobody answered."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Approval,
    output: %{"answer" => "approved", "note" => "Fine", "by" => "lena@site.test"}
end

defmodule MishkaAutomation.StepTypeOutputTest.Script do
  @moduledoc "A script step hands on what the script returned and what it logged."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Script,
    output: %{"result" => %{"ok" => true}, "log" => ["checked"]}
end

defmodule MishkaAutomation.StepTypeOutputTest.Log do
  @moduledoc "A log step hands on the line it wrote and the run's input."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Log,
    output: %{"level" => "warn", "message" => "Order 42 got 503", "input" => %{"order" => 42}}
end

defmodule MishkaAutomation.StepTypeOutputTest.Notify do
  @moduledoc "A notify step hands on whom it told and what."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Notify,
    output: %{"to" => ["role:editor"], "title" => "Order 42 is in", "text" => "It costs 9 EUR."}
end

defmodule MishkaAutomation.StepTypeOutputTest.Answer do
  @moduledoc "An answer step hands on what the caller was told."
  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.Answer,
    output: %{"answer" => %{"order" => 7, "said" => "accepted"}}
end

defmodule MishkaAutomation.StepTypeOutputTest.Delay do
  @moduledoc "A delay says nothing of what it hands on."
  use MishkaAutomation.Test.StepTypeCase, module: MishkaAutomation.StepType.Delay
end

defmodule MishkaAutomation.StepTypeOutputTest do
  @moduledoc """
  A step type says what it hands to the next step (#63): its output shape is drawn as code, one
  line per value with its kind and its doc, and a type that does not say has none.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.StepType.Output

  # The core step types that hand on nothing of their own, or what only their settings say.
  @silent ~w(caught cms.tool_call data.transform delay fan_out for_each join question recover)

  test "every core step type keeps the contract" do
    for module <- Plugins.core(:step_types) do
      MishkaAutomation.Test.StepTypeCase.check_names!(module)
      MishkaAutomation.Test.StepTypeCase.check_output!(module, nil)
    end

    says_none =
      for module <- Plugins.core(:step_types), Output.of(module) == nil, do: Plugins.key(module)

    assert Enum.sort(says_none) == @silent
  end

  test "the output is drawn as code, a value per line with its kind and doc" do
    code = Output.code(StepType.Http)

    assert code =~ ~r/"status": number,\s+\/\/ The status code, like 200\./
    assert code =~ ~s("body": any)
    assert String.starts_with?(code, "{") and String.ends_with?(code, "}")
    assert Output.code(StepType.Delay) == nil
    assert Output.entries(nil) == []
  end
end
