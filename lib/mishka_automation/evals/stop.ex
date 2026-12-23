# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Stop do
  @moduledoc """
  The `:stop` change of a `MishkaAutomation.EvalRun`: a person ends a run that still runs. The
  examples that ran keep their result, no gate opens (each says how far the run came), and the
  suite keeps the verdict of its last finished run; a full run it is one of goes on with the next
  suite. Its job stops at its next write. A run that ended
  before the press is refused as stale.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.{FullRuns, Gates}
  alias MishkaAutomation.EvalSuite

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.filter(Ash.Expr.expr(state == :running))
    |> Ash.Changeset.before_action(&stopped/1)
    |> Ash.Changeset.after_transaction(fn
      changeset, {:ok, run} ->
        Gates.settle(run, changeset.context[:eval_subject])
        FullRuns.next(run.full_run_id, run.site_id)
        {:ok, run}

      _changeset, error ->
        error
    end)
  end

  defp stopped(%{data: run} = changeset) do
    suite = Ash.get!(EvalSuite, run.suite_id, tenant: run.site_id, authorize?: false)

    ended = %{
      state: :stopped,
      failure: plain("default", gettext_noop("A person stopped it."), []),
      finished_at: DateTime.utc_now()
    }

    changeset
    |> Ash.Changeset.force_change_attributes(ended)
    |> Ash.Changeset.force_change_attribute(
      :gates,
      run |> struct(ended) |> Gates.decide(suite.subject)
    )
    |> Ash.Changeset.put_context(:eval_subject, suite.subject)
  end
end
