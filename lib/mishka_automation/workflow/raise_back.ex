# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.RaiseBack do
  @moduledoc """
  Taking back a raise a moment after it, as the person who made it: the workflow goes back one level
  with the end of the raise that ran before it (`MishkaAutomation.Workflow :undo_raise`), and the
  ledger's `undone` line names the entry it takes back (`evidence["undoes"]`), so the evidence is
  measured as if the raise had never been. Of a request's answer
  (`MishkaAutomation.Resources.Changes.UndoLevelAnswer`) and of "Raise anyway" on the workflow's page
  (`straight/3`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{LevelChange, Scope, Workflow}
  alias MishkaAutomation.Workflow.Trust

  @doc """
  Takes back the raise `actor` made of the workflow `id` with no request. The sentence of why not when
  more than `MishkaAutomation.Workflow.Trust.undo_seconds/0` went by, when the last raise is another
  person's, or when the level changed since; an error of the action as it is.
  """
  @spec straight(String.t(), map(), DateTime.t()) ::
          {:ok, Workflow.t()} | {:error, String.t() | term()}
  def straight(id, actor, now \\ DateTime.utc_now()) do
    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
         entry = entry(workflow, :raised, actor),
         nil <- refusal(workflow, entry, now) do
      take_back(workflow, entry, actor)
    else
      why when is_binary(why) -> {:error, why}
      {:error, error} -> {:error, error}
    end
  end

  defp refusal(%{level: level}, %{level: level, inserted_at: at}, now) do
    if DateTime.diff(now, at, :second) > Trust.undo_seconds(),
      do: gettext("It is too late to take this back.")
  end

  defp refusal(_workflow, _entry, _now), do: changed_text()

  @doc "Why a raise is not taken back once the level is another one."
  @spec changed_text() :: String.t()
  def changed_text, do: gettext("Its level changed since. Lower it from the workflow's page.")

  @doc "Takes `workflow` back the one level its ledger `entry` raised it, as `actor`."
  @spec take_back(Workflow.t(), LevelChange.t() | nil, map()) ::
          {:ok, Workflow.t()} | {:error, term()}
  def take_back(workflow, entry, actor) do
    params = %{
      level: workflow.level - 1,
      until: until_before(entry),
      evidence: undoes(entry)
    }

    Scope.update(workflow, :undo_raise, params, actor)
  end

  @doc "The newest ledger entry of `kind` that `actor` made of `workflow`, or nil. One read."
  @spec entry(Workflow.t(), atom(), map()) :: LevelChange.t() | nil
  def entry(workflow, kind, actor) do
    LevelChange
    |> Ash.Query.filter(workflow_id == ^workflow.id and kind == ^kind and by_id == ^actor.id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(tenant: workflow.site_id, authorize?: false)
    |> case do
      {:ok, entry} -> entry
      _none -> nil
    end
  end

  @doc "The evidence of the `undone` line of `entry`: what it kept, and that it is taken back."
  @spec undoes(LevelChange.t() | nil) :: map()
  def undoes(%{id: id, evidence: evidence}),
    do: (evidence || %{}) |> Map.delete("until_before") |> Map.put("undoes", id)

  def undoes(_none), do: %{}

  @doc """
  `evidence` with the end `until` of the raise that runs now under `"until_before"`: what taking the
  next raise back puts in place again.
  """
  @spec keep_until(map(), DateTime.t() | nil) :: map()
  def keep_until(evidence, nil), do: Map.put(evidence, "until_before", nil)

  def keep_until(evidence, until),
    do: Map.put(evidence, "until_before", DateTime.to_iso8601(until))

  defp until_before(%{evidence: %{"until_before" => until}}) when is_binary(until) do
    case DateTime.from_iso8601(until) do
      {:ok, at, _offset} -> at
      _bad -> nil
    end
  end

  defp until_before(_entry), do: nil
end
