# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.LevelRequestEnded do
  @moduledoc """
  A request to go up (a level card, `MishkaAutomation.Resources.Fragments.WaitLevel`) that ended
  by itself writes its line of the workflow's level history (`:level_changed`, in the same
  transaction), with its workflow's name, the level it was asked from (`from`) and the one it
  asked for (`level`), as a refusal does:

    * `how: :closed` (`MishkaAutomation.Wait :close_level_request`): its workflow moved, so the
      request no longer fits. The why says how: "Closed: the workflow moved to level 3.", "was
      paused." or "was archived."; the person whose change closed it is its `by`;
    * `how: :expired` (`MishkaAutomation.Wait :expire`): nobody answered it in the days its site
      gives a request (`MishkaAutomation.Workflow.Trust.rule/1`, `request_days`), by nobody.

  Either way the request is no longer open, so the workflow may ask again
  (`MishkaAutomation.Workflow.Trust.may_ask/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Signals

  @impl true
  def change(changeset, opts, context) do
    how = Keyword.fetch!(opts, :how)

    Changeset.after_action(changeset, fn changeset, wait ->
      fields = Map.merge(base(wait), ended(how, changeset, wait, context.actor))

      with :ok <- Ash.Signals.emit(changeset, Signals, :level_changed, fields), do: {:ok, wait}
    end)
  end

  defp base(%{decision: decision} = wait) do
    decision = decision || %{}
    from = decision["from"]

    %{
      workflow_id: wait.workflow_id,
      workflow_name: decision["workflow_name"],
      from: from,
      level: decision["to"] || (from || 1) + 1,
      evidence: %{"request_id" => wait.id}
    }
  end

  defp ended(:closed, changeset, _wait, actor) do
    reason =
      reason(
        Changeset.get_argument(changeset, :workflow_state),
        Changeset.get_argument(changeset, :workflow_level)
      )

    %{kind: :closed, reason: reason, by_id: actor && Map.get(actor, :id)}
  end

  defp ended(:expired, _changeset, wait, _actor) do
    days = max(DateTime.diff(wait.until || DateTime.utc_now(), wait.inserted_at, :day), 1)

    %{
      kind: :expired,
      reason:
        ngettext(
          "Expired: nobody answered it in a day.",
          "Expired: nobody answered it in %{count} days.",
          days
        )
    }
  end

  defp reason(:archived, _level), do: gettext("Closed: the workflow was archived.")
  defp reason(:paused, _level), do: gettext("Closed: the workflow was paused.")
  defp reason(_state, level), do: gettext("Closed: the workflow moved to level %{n}.", n: level)
end
