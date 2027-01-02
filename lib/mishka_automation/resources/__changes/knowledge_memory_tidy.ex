# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeMemoryTidy do
  @moduledoc """
  "Clean what is here" on a `MishkaAutomation.KnowledgeMemory` (`MishkaAutomation.Knowledge.Tidy`):

    * `step: :ask` (`:clean`, `:undo_clean`) keeps what is asked for and who asked, and queues the job;
    * `step: :run` (`:tidy`, that job's own) does it before the action's write, outside a transaction, and keeps what came of it;
    * `step: :failed` keeps the sentence once the job stopped with an error three times.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Tidy

  @impl true
  def init(opts) do
    if opts[:step] in [:ask, :run, :failed],
      do: {:ok, opts},
      else: {:error, "step is :ask, :run or :failed"}
  end

  @impl true
  def change(changeset, opts, context), do: step(changeset, opts[:step], opts[:tidy], context)

  defp step(changeset, :ask, tidy, %{actor: actor}) do
    changeset
    |> Changeset.force_change_attribute(:tidy, tidy)
    |> Changeset.force_change_attribute(:tidied, asked(tidy, changeset.data.tidied, actor))
    |> Changeset.after_transaction(fn
      _changeset, {:ok, memory} ->
        AshOban.run_trigger(memory, :tidy, tenant: memory.site_id)
        {:ok, memory}

      _changeset, refused ->
        refused
    end)
  end

  defp step(changeset, :run, _tidy, _context) do
    Changeset.before_action(changeset, fn changeset ->
      ended(changeset, Tidy.run(changeset.data))
    end)
  end

  defp step(changeset, :failed, _tidy, _context),
    do: ended(changeset, Tidy.failed(changeset.data.tidied))

  defp ended(changeset, tidied) do
    changeset
    |> Changeset.force_change_attribute(:tidy, nil)
    |> Changeset.force_change_attribute(:tidied, tidied)
  end

  defp asked(:clean, _last, actor), do: %{"id" => Ash.UUIDv7.generate(), "by_id" => actor.id}
  defp asked(:undo, last, actor), do: Map.put(last, "by_id", actor.id)
end
