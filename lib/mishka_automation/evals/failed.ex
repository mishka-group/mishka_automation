# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Failed do
  @moduledoc """
  The `:run_failed` change of a `MishkaAutomation.EvalSuite`: once a run's job stopped with an
  error after its tries, its run that was left running is kept as failed, its gates not checked. A
  run asked since is still asked.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.Runner

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: suite} = changeset ->
      Runner.failed(
        suite,
        plain("default", gettext_noop("It stopped with an error. Run it again."), [])
      )

      changeset
    end)
  end
end
