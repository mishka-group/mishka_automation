# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.EvalReach do
  @moduledoc """
  Which eval suites a person reaches, with their examples, runs and results (#328), as a filter.

  Two permissions meet here. `…:automation:evals` reads every suite and how its runs went. What an
  example asks and what it got belong to the part the suite is of: they are read only with that
  part's own permission, the `readers` its subject names (`MishkaAutomation.Evals.Subject`), or
  with the permission of Evals when it names none. And a person who reads a part reads its suite
  with no permission of Evals. So a reader of Evals without Knowledge reads that its suite passed
  37 of 40, and no question of it.

  | | A suite, a run | An example, a result |
  |---|---|---|
  | read | `evals`, or the part's readers | the part's readers |
  | write | the part's managers, or `evals:write` with the part's readers | the same |

  A suite whose subject is not installed shows its runs to a reader of Evals, its examples to
  nobody.

      authorize_if {EvalReach, of: :result}
      authorize_if {EvalReach, of: :case, write: true}

  No query: the subjects are the installed modules, and the filter names the ones the person
  reaches.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @evals ["admin:dashboard:automation:evals", "admin:api:automation:evals"]
  @write ["admin:dashboard:automation:evals:write", "admin:api:automation:evals:write"]

  @impl true
  def describe(opts),
    do: "actor may #{if opts[:write], do: "change", else: "read"} the #{opts[:of]}"

  @impl true
  def filter(actor, _authorizer, opts) do
    case opts[:of] in [:suite, :run] and opts[:write] != true and evals?(actor) do
      true -> expr(true)
      false -> of(opts[:of], subjects(actor, opts[:write] == true))
    end
  end

  defp of(_of, []), do: expr(false)
  defp of(:suite, keys), do: expr(subject in ^keys)
  defp of(of, keys) when of in [:case, :run], do: expr(suite.subject in ^keys)
  defp of(:result, keys), do: expr(run.suite.subject in ^keys)

  @doc """
  The keys of the subjects whose examples and results `actor` reads or, with `write?`, whose
  suites and examples they change.
  """
  @spec subjects(map() | nil, boolean()) :: [String.t()]
  def subjects(actor, write? \\ false) do
    for subject <- Plugins.all(:eval_subjects),
        values = Plugins.values(subject),
        reaches?(actor, values, write?),
        do: values.key
  end

  defp reaches?(actor, values, false), do: holds?(actor, readers(values.readers))

  defp reaches?(actor, values, true) do
    holds?(actor, values.managers) or
      (holds?(actor, @write) and reaches?(actor, values, false))
  end

  # Writing Evals reads it too.
  defp readers([]), do: @evals ++ @write
  defp readers(readers), do: readers

  defp evals?(actor), do: holds?(actor, @evals ++ @write)

  defp holds?(nil, _permissions), do: false
  defp holds?(_actor, []), do: false
  defp holds?(actor, names), do: AccessPermissions.match?(actor, %{}, permissions: names)
end
