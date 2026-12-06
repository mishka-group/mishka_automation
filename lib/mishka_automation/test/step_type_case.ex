# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StepTypeCase do
  @moduledoc """
  The contract of a step type (`MishkaAutomation.StepType`) as one `use` line in a developer's own
  suite:

      defmodule MyExtension.PingTest do
        use MishkaAutomation.Test.StepTypeCase,
          module: MyExtension.StepType.Ping,
          output: %{"ms" => 42}
      end

  It checks its key, label and summary, that its settings module builds (when it has one) and
  that the One step type page can list its form (`MishkaAutomation.StepType.Page.Fields`). When the
  type says what it hands on (`output/0`), its output shape must be a guarded_struct that names
  every value it holds, and the `output:` example, an output as a run of it gives one, must build
  with that shape.
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)
    example = Keyword.get(opts, :output)

    quote do
      @step_type unquote(module)
      @example unquote(example)

      test "#{inspect(@step_type)} names itself as a step type" do
        MishkaAutomation.Test.StepTypeCase.check_names!(@step_type)
      end

      test "#{inspect(@step_type)} says what it hands on, in a shape its output builds with" do
        MishkaAutomation.Test.StepTypeCase.check_output!(@step_type, @example)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.StepType.Output
  alias MishkaAutomation.StepType.Page.Fields

  @doc false
  def check_names!(module) do
    assert MishkaAutomation.Plugins.kind?(:step_types, module),
           "#{inspect(module)} uses MishkaAutomation.StepType"

    info = module.info()
    assert info.label != ""
    assert info.summary != ""

    case info.settings do
      nil ->
        :ok

      settings ->
        assert Code.ensure_loaded?(settings) and function_exported?(settings, :builder, 1)
    end

    for row <- Fields.rows(module), do: assert(row.label != "")
  end

  @doc false
  def check_output!(module, example) do
    case Output.of(module) do
      nil ->
        assert is_nil(example),
               "an output example is given, but #{inspect(module)} has no output/0"

      shape ->
        assert Code.ensure_loaded?(shape) and function_exported?(shape, :builder, 1),
               "output/0 is a guarded_struct module"

        assert [_ | _] = Output.entries(module), "its output shape names its values"
        assert is_binary(Output.code(module))
        example!(shape, example)
    end
  end

  defp example!(_shape, nil), do: :ok

  defp example!(shape, example) do
    assert {:ok, _built} = shape.builder(example),
           "the output example builds with #{inspect(shape)}"
  end
end
