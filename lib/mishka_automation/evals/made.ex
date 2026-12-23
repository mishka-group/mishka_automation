# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Made do
  @moduledoc """
  The change of `MishkaAutomation.EvalSuite :make` and `:master_make` ("New suite", #329): a suite a
  person makes of an installed subject. It takes the part from the subject, stops nothing, reads as
  its maker, and brings along the examples of `copy_of`, another suite of the same subject the
  person may read, as examples written by hand. One read and one insert for those.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalSuite, Plugins}

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    subject = Ash.Changeset.get_attribute(changeset, :subject)

    case testable(subject || "") do
      {:ok, module} ->
        changeset
        |> Ash.Changeset.force_change_attributes(%{
          kind: :made,
          stops: :nothing,
          part: Plugins.values(module).part,
          reader_id: actor && actor.id
        })
        |> along(Ash.Changeset.get_argument(changeset, :copy_of), subject, actor)

      :error ->
        Ash.Changeset.add_error(changeset,
          field: :subject,
          message: dgettext("errors", "Pick what it tests.")
        )
    end
  end

  # A subject of workflows has a suite for each of them and none a person makes.
  defp testable(subject) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         false <- function_exported?(module, :step_types, 0),
         do: {:ok, module},
         else: (_none -> :error)
  end

  defp along(changeset, nil, _subject, _actor), do: changeset

  defp along(changeset, copy_of, subject, actor) do
    changeset
    |> Ash.Changeset.before_action(fn changeset ->
      case copied(copy_of, subject, site_id(changeset), actor) do
        nil ->
          Ash.Changeset.add_error(changeset,
            field: :copy_of,
            message: dgettext("errors", "That suite is not here, or it tests something else.")
          )

        cases ->
          Ash.Changeset.put_context(changeset, :eval_cases, cases)
      end
    end)
    |> Ash.Changeset.after_action(fn changeset, suite ->
      written(changeset.context[:eval_cases], suite)
      {:ok, suite}
    end)
  end

  defp site_id(changeset),
    do: Ash.Changeset.get_attribute(changeset, :site_id) || changeset.tenant

  defp copied(suite_id, subject, site_id, actor) do
    EvalSuite
    |> Ash.Query.filter(id == ^suite_id and subject == ^subject)
    |> Ash.Query.load(cases: Ash.Query.select(EvalCase, [:name, :input, :expect, :held]))
    |> Ash.read_one!(actor: actor, tenant: site_id)
    |> then(&(&1 && &1.cases))
  end

  defp written([], _suite), do: :ok

  defp written(cases, suite) do
    %Ash.BulkResult{status: :success} =
      cases
      |> Enum.map(
        &(&1
          |> Map.take([:name, :input, :expect, :held])
          |> Map.put(:suite_id, suite.id))
      )
      |> Ash.bulk_create(EvalCase, :copy,
        tenant: suite.site_id,
        authorize?: false,
        return_errors?: true
      )

    :ok
  end
end
