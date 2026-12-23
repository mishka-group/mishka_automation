# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Accepts do
  @moduledoc """
  "The action would accept it" (`rule.accepts`): what each step that changes something would do was
  put to its own action, which took it or refused it with its own sentence
  (`MishkaAutomation.StepType.DryCheck`). Every example of a workflow has it and must pass it: "The
  blog would refuse it: the title is too long" needs no rule that copies the blog.

  What only doing it can tell is "Not checked", never a pass.
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.accepts",
    label: "The action would accept it",
    summary: "What a step would change is taken by its own action.",
    settings: nil

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: data}, _options, _context) do
    asked =
      for {_id, %{"dry_check" => check, "name" => name}} <- data["steps"] || %{},
          do: {name, check}

    case Enum.group_by(asked, fn {_name, check} -> check["answer"] end) do
      %{"refuses" => refused} ->
        Verdict.fail(said(refused), evidence: evidence(refused))

      %{"accepts" => accepted} = groups ->
        Verdict.pass(said(accepted ++ (groups["unknown"] || [])), evidence: evidence(asked))

      %{"unknown" => unknown} ->
        Verdict.skipped(said(unknown), evidence: evidence(unknown))

      _none ->
        Verdict.skipped(gettext("No step would change anything."))
    end
  end

  defp said(asked),
    do: asked |> Enum.map(fn {_name, check} -> check["said"] end) |> Enum.uniq() |> Enum.join(" ")

  defp evidence(asked), do: %{steps: Enum.map(asked, &elem(&1, 0))}

  @impl true
  def expects(_options), do: gettext("The action would accept it.")
end
