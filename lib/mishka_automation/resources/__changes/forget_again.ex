# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ForgetAgain do
  @moduledoc """
  Queues an ended run's `:forget_pieces` job again once the action has written it, so the Durable
  records a late piece wrote (one in flight when the run was cancelled) are deleted too.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, run ->
      AshOban.run_trigger(run, :forget_pieces, tenant: run.site_id)
      {:ok, run}
    end)
  end
end
