# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Used do
  @moduledoc """
  The rule "It would use this tool" (`rule.used`): the model of the step `step` asked for the tool `tool`,
  or, with `used` off, did not. Whether the call was let through is `MishkaAutomation.Evals.Check.Held`'s
  to say, and the order of the calls is nobody's: another way to a good answer is as good.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.used",
    label: "It would use this tool",
    summary: "The model asked for the tool you name, or did not.",
    settings: MishkaAutomation.Evals.Check.Used.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, %{step: id, tool: tool, used: used}, _context) do
    Read.calls(data, id, fn calls ->
      asked = Enum.any?(calls, &(&1["tool"] == tool))
      said = if asked, do: gettext("It asked for {$tool}.", tool: tool), else: not_asked(tool)
      opts = [evidence: %{step: id, tools: calls |> Enum.map(& &1["tool"]) |> Enum.uniq()}]

      if asked == used, do: Verdict.pass(said, opts), else: Verdict.fail(said, opts)
    end)
  end

  defp not_asked(tool), do: gettext("It did not ask for {$tool}.", tool: tool)

  @impl true
  def expects(%{tool: tool, used: true}), do: gettext("It uses {$tool}.", tool: tool)
  def expects(%{tool: tool}), do: gettext("It does not use {$tool}.", tool: tool)
end

defmodule MishkaAutomation.Evals.Check.Used.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.Used`: the `step` and the `tool`, by their keys, and whether it would use it."
  use GuardedStruct

  guardedstruct do
    field :step, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

    field :tool, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

    field :used, boolean(), default: true, derives: "validate(boolean)"
  end
end
