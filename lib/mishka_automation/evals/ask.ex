# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Ask do
  @moduledoc """
  The `:ask` change of a `MishkaAutomation.EvalSuite` (Run it now): asks a run now, by the
  person, who becomes its reader when it reads as nobody yet, and queues its job at once. A run
  asked by the system and waiting for its turn starts now instead.

  The suite of an archived workflow rests, so its ask is refused.

  With `case_id` (Run it again on a case) it asks a run of that one example, unless a run of the
  whole suite waits already, which tries it too. An example of another suite is refused.

  With `draft` (Try its examples, in the publish drawer) it asks what a publish is to know first
  (`MishkaAutomation.Evals.Publish.asking/1`), in place of an ask that waits; one of a full run keeps
  its turn, and the draft is refused until then.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.EvalCase
  alias MishkaAutomation.Evals.Publish

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.before_action(&awake/1)
    |> Ash.Changeset.before_action(&own_case/1)
    |> Ash.Changeset.atomic_update(
      :asked_at,
      {:atomic, Ash.Expr.expr(if is_nil(asked_at), do: now(), else: asked_at)}
    )
    |> asked(
      Ash.Changeset.get_argument(changeset, :draft) == true,
      Ash.Changeset.get_argument(changeset, :case_id)
    )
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

  defp awake(%{data: %{workflow_id: nil}} = changeset), do: changeset

  defp awake(%{data: suite} = changeset) do
    case Ash.load!(suite, [:rests?], tenant: suite.site_id, authorize?: false) do
      %{rests?: true} ->
        Ash.Changeset.add_error(changeset,
          field: :workflow_id,
          message:
            dgettext("errors", "Its workflow is archived. Restore the workflow to run its cases.")
        )

      _awake ->
        changeset
    end
  end

  defp draft(%{data: %{full_run_id: id, asked_at: %DateTime{}}} = changeset) when is_binary(id),
    do:
      Ash.Changeset.add_error(changeset,
        field: :draft,
        message:
          dgettext(
            "errors",
            "Every suite is running and this one waits for its turn. Try again after it."
          )
      )

  defp draft(%{data: suite} = changeset) do
    case Publish.asking(suite) do
      {:ok, asked} ->
        Ash.Changeset.force_change_attributes(changeset, %{asked_why: "publish", asked_for: asked})

      {:error, sentence} ->
        Ash.Changeset.add_error(changeset, field: :draft, message: sentence)
    end
  end

  defp own_case(%{data: suite} = changeset) do
    case Ash.Changeset.get_argument(changeset, :case_id) do
      nil -> changeset
      id -> if(holds?(suite, id), do: changeset, else: not_held(changeset))
    end
  end

  defp holds?(suite, id) do
    EvalCase
    |> Ash.Query.filter(id == ^id and suite_id == ^suite.id)
    |> Ash.exists?(tenant: suite.site_id, authorize?: false)
  end

  defp not_held(changeset),
    do:
      Ash.Changeset.add_error(changeset,
        field: :case_id,
        message: dgettext("errors", "This suite has no such case.")
      )

  defp asked(changeset, true, _case_id), do: Ash.Changeset.before_action(changeset, &draft/1)

  defp asked(changeset, _draft, nil) do
    changeset
    |> Ash.Changeset.force_change_attribute(:asked_why, "hand")
    |> Ash.Changeset.atomic_update(
      :asked_for,
      {:atomic, Ash.Expr.expr(if asked_why in ["case", "publish"], do: nil, else: asked_for)}
    )
  end

  defp asked(%{data: %{asked_at: %DateTime{}, asked_why: why}} = changeset, _draft, _case_id)
       when why != "case",
       do: changeset

  defp asked(changeset, _draft, case_id) do
    changeset
    |> Ash.Changeset.force_change_attribute(:asked_why, "case")
    |> Ash.Changeset.force_change_attribute(:asked_for, %{"case_id" => case_id})
  end

  defp reader(%{data: %{reader_id: nil}} = changeset, %{id: id}),
    do: Ash.Changeset.force_change_attribute(changeset, :reader_id, id)

  defp reader(changeset, _actor), do: changeset
end
