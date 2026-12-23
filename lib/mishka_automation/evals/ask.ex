# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Ask do
  @moduledoc """
  The `:ask` change of a `MishkaAutomation.EvalSuite` (Run it now): asks a run now, by the
  person, who becomes its reader when it reads as nobody yet, and queues its job at once. A run
  asked by the system and waiting for its turn starts now instead.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.atomic_update(
      :asked_at,
      {:atomic, Ash.Expr.expr(if is_nil(asked_at), do: now(), else: asked_at)}
    )
    |> Ash.Changeset.force_change_attribute(:asked_why, "hand")
    |> Ash.Changeset.force_change_attribute(:asked_by_id, actor && actor.id)
    |> reader(actor)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, suite} ->
        AshOban.run_trigger(suite, :run,
          tenant: suite.site_id,
          replace: [scheduled: [:scheduled_at]]
        )

        {:ok, suite}

      _changeset, error ->
        error
    end)
  end

  defp reader(%{data: %{reader_id: nil}} = changeset, %{id: id}),
    do: Ash.Changeset.force_change_attribute(changeset, :reader_id, id)

  defp reader(changeset, _actor), do: changeset
end
