# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowFinding do
  @moduledoc """
  Marks a `MishkaAutomation.Finding` as known, with why and who, or makes it new again (`back: true`).
  Known holds until it gets worse, so what it is now is kept beside it.

  A finding of a check of security is refused here: it takes a second person
  (`MishkaAutomation.Resources.Changes.AskKnown`), whose yes comes with `card: true`.

  Once it is known, and nothing else new keeps the same step, the run it kept goes on
  (`MishkaAutomation.Evals.Findings.release/2`), after the finding's own transaction. The record says
  how that went in its metadata, `:released` (`:released`, `:waits`, `:nothing`). The journal of the
  run that met it last says who marked what as known, and why (`MishkaAutomation.Engine.Lines`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Evals.Findings

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    case {opts[:back], opts[:card]} do
      {true, _card} -> back(changeset)
      {_know, true} -> answered(changeset, actor)
      _know -> alone(changeset, actor)
    end
  end

  defp back(%{data: %{seen: :known}} = changeset) do
    Changeset.force_change_attributes(changeset, %{
      seen: :new,
      known_times: nil,
      known_measure: nil,
      known_why: nil,
      known_at: nil,
      known_by_id: nil
    })
  end

  defp back(changeset),
    do: Changeset.add_error(changeset, field: :seen, message: gettext("It is new already."))

  defp alone(%{data: %{security: true}} = changeset, _actor) do
    Changeset.add_error(changeset,
      field: :why,
      message:
        gettext(
          "A security check found this, so one person can't mark it as known. Ask for a second one."
        )
    )
  end

  defp alone(changeset, actor),
    do: known(changeset, Changeset.get_argument(changeset, :why), actor)

  defp answered(changeset, actor) do
    changeset = Changeset.force_change_attributes(changeset, %{asked_why: nil, asked_by_id: nil})

    case Changeset.get_argument(changeset, :yes) do
      true -> known(changeset, changeset.data.asked_why, actor)
      _no -> changeset
    end
  end

  defp known(%{data: finding} = changeset, why, actor) do
    changeset
    |> Changeset.force_change_attributes(%{
      seen: :known,
      known_times: finding.times,
      known_measure: finding.measure,
      known_why: why,
      known_at: DateTime.utc_now(),
      known_by_id: actor && actor.id
    })
    |> Changeset.after_transaction(fn
      _changeset, {:ok, known} ->
        :ok = Lines.finding_known(known, actor)
        {:ok, Ash.Resource.put_metadata(known, :released, Findings.release(known, actor))}

      _changeset, error ->
        error
    end)
  end
end
