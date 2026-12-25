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
  its turn, and the draft is refused until then. With `model` (Try it now, on the Models tab) it asks the
  same of another model (`MishkaAutomation.Evals.OnModel.asking/3`), of one `job` when named and of the one
  example `case_id` when given (Run it on another model, in a case's drawer), and with
  `skill` and `skill_version` of a skill's version that is not live yet
  (`MishkaAutomation.Evals.OnSkill.asking/3`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.EvalCase
  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals.{OnModel, OnSkill, Publish}

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.before_action(&awake/1)
    |> Ash.Changeset.before_action(&own_case/1)
    |> Ash.Changeset.atomic_update(
      :asked_at,
      {:atomic, Ash.Expr.expr(if is_nil(asked_at), do: now(), else: asked_at)}
    )
    |> asked(tries(changeset), Ash.Changeset.get_argument(changeset, :case_id))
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

  # What a person tries before they use it: the draft of the workflow, another model, or a skill's draft.
  defp tries(changeset) do
    model = Ash.Changeset.get_argument(changeset, :model)
    skill = Ash.Changeset.get_argument(changeset, :skill)

    cond do
      Ash.Changeset.get_argument(changeset, :draft) == true -> :draft
      is_binary(model) -> {:model, model, Ash.Changeset.get_argument(changeset, :job)}
      is_binary(skill) -> {:skill, skill, Ash.Changeset.get_argument(changeset, :skill_version)}
      true -> nil
    end
  end

  defp field(:draft), do: :draft
  defp field({:model, _id, _job}), do: :model
  defp field({:skill, _slug, _number}), do: :skill

  defp tried(%{data: %{full_run_id: id, asked_at: %DateTime{}}} = changeset, what)
       when is_binary(id),
       do:
         Ash.Changeset.add_error(changeset,
           field: field(what),
           message:
             dgettext(
               "errors",
               "Every suite is running and this one waits for its turn. Try again after it."
             )
         )

  defp tried(%{data: suite} = changeset, what) do
    case asking(suite, what, Ash.Changeset.get_argument(changeset, :case_id)) do
      {why, {:ok, asked}} ->
        Ash.Changeset.force_change_attributes(changeset, %{asked_why: why, asked_for: asked})

      {_why, {:error, sentence}} ->
        Ash.Changeset.add_error(changeset, field: field(what), message: sentence)
    end
  end

  defp asking(suite, :draft, _case_id), do: {"publish", Publish.asking(suite)}

  defp asking(suite, {:model, id, job}, case_id),
    do: {"model", OnModel.asking(suite, id, job: job, case_id: case_id)}

  defp asking(suite, {:skill, slug, number}, _case_id),
    do: {"skill", OnSkill.asking(suite, slug, number)}

  defp own_case(%{data: suite} = changeset) do
    case Ash.Changeset.get_argument(changeset, :case_id) do
      nil -> changeset
      id -> if(holds?(suite, id), do: changeset, else: not_held(changeset))
    end
  end

  defp holds?(suite, id) do
    EvalCase
    |> Ash.Query.filter(id == ^id and suite_id == ^suite.id and is_nil(wrong_at))
    |> Ash.exists?(tenant: suite.site_id, authorize?: false)
  end

  defp not_held(changeset),
    do:
      Ash.Changeset.add_error(changeset,
        field: :case_id,
        message: dgettext("errors", "This suite has no such case.")
      )

  defp asked(changeset, nil, nil) do
    changeset
    |> Ash.Changeset.force_change_attribute(:asked_why, "hand")
    |> Ash.Changeset.atomic_update(
      :asked_for,
      {:atomic, Ash.Expr.expr(if asked_why in ^["case" | tried()], do: nil, else: asked_for)}
    )
  end

  defp asked(%{data: %{asked_at: %DateTime{}, asked_why: why}} = changeset, nil, _case_id)
       when why != "case",
       do: changeset

  defp asked(changeset, nil, case_id) do
    changeset
    |> Ash.Changeset.force_change_attribute(:asked_why, "case")
    |> Ash.Changeset.force_change_attribute(:asked_for, %{"case_id" => case_id})
  end

  defp asked(changeset, what, _case_id),
    do: Ash.Changeset.before_action(changeset, &tried(&1, what))

  defp reader(%{data: %{reader_id: nil}} = changeset, %{id: id}),
    do: Ash.Changeset.force_change_attribute(changeset, :reader_id, id)

  defp reader(changeset, _actor), do: changeset
end
