# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.EvalReach do
  @moduledoc """
  Which eval suites a person reaches, with their examples, runs and results (#328), as a filter.

  A suite is read with the permission of the part it belongs to: the `readers` its subject names
  (`MishkaAutomation.Evals.Subject`), or the permission of Evals when it names none. The same holds
  for its examples, its runs and their results, so a person who may not read a part sees no number
  of it: a reader of Evals without Knowledge finds no row "Knowledge search", nor how it did.
  `…:automation:evals` is what opens the Evals page.

  | | A suite, an example, a run, a result |
  |---|---|
  | read | the part's readers |
  | write | the part's managers, or `evals:write` with the part's readers |

  A run that waits to become an example (`MishkaAutomation.EvalCandidate`, #331) is read by who may
  write the suite, never by its other readers.

  A suite whose subject is not installed is listed to a reader of Evals, with its runs, and its
  examples to nobody. A workflow's suite also needs the workflow itself
  (`MishkaAutomation.Resources.Checks.ProjectRole`), which each resource's policies ask beside this.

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
    write? = opts[:write] == true
    gone? = !write? and opts[:of] in [:suite, :run] and evals?(actor)
    of(opts[:of], subjects(actor, write?), gone? && installed())
  end

  defp of(_of, [], false), do: expr(false)
  defp of(:suite, keys, false), do: expr(subject in ^keys)
  defp of(:suite, keys, installed), do: expr(subject in ^keys or subject not in ^installed)
  defp of(:result, keys, _none), do: expr(run.suite.subject in ^keys)
  defp of(_of, keys, false), do: expr(suite.subject in ^keys)

  defp of(:run, keys, installed),
    do: expr(suite.subject in ^keys or suite.subject not in ^installed)

  defp installed, do: Enum.map(Plugins.all(:eval_subjects), &Plugins.key/1)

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
