# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.EvalCaseFits do
  @moduledoc """
  Holds an example a person writes (`MishkaAutomation.EvalCase`) to its own site and to what its
  suite can run: its suite is a row of the site the example is kept for, its input is what the
  suite's subject takes, and each check it expects is installed and builds its options
  (`MishkaAutomation.Evals.Expectations`). The input is kept as the subject answers it and `expect`
  in its one shape.

  A suite of another site and one that does not exist are refused with the same words, so the
  answer does not tell which ids exist elsewhere; a subject refuses an id of another site the same
  way. The suite of an archived workflow rests, so no example is added to it and none is changed
  until the workflow is restored; the suite's own work (`rests?: true`) may. One read of the suite, and what the subject reads, when the input, the expectation or the
  suite changed.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Evals.Expectations
  alias MishkaAutomation.EvalSuite

  @impl true
  def change(changeset, opts, _context) do
    case Enum.any?([:suite_id, :input, :expect], &Changeset.changing_attribute?(changeset, &1)) do
      true -> fits(changeset, site_id(changeset), opts[:rests?] == true)
      false -> changeset
    end
  end

  defp site_id(changeset),
    do:
      changeset.tenant || Changeset.get_attribute(changeset, :site_id) ||
        Map.get(changeset.data, :site_id)

  defp fits(changeset, site_id, rests?) do
    input = Changeset.get_attribute(changeset, :input) || %{}
    expect = changeset |> Changeset.get_attribute(:expect) |> List.wrap()

    with {:ok, subject} <-
           subject(Changeset.get_attribute(changeset, :suite_id), site_id, rests?),
         {:ok, fitting} <-
           Expectations.fit(subject, input, Enum.map(expect, &Expected.load/1), site_id) do
      Changeset.force_change_attributes(changeset, %{
        input: fitting.input,
        expect: Enum.map(fitting.expect, &Expected.dump/1)
      })
    else
      {:error, field, sentence} ->
        Changeset.add_error(changeset, field: field, message: sentence)

      :error ->
        Changeset.add_error(changeset,
          field: :suite_id,
          message: gettext("That suite is not here.")
        )
    end
  end

  defp subject(id, site_id, may_rest?) when is_binary(id) and is_binary(site_id) do
    EvalSuite
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:subject])
    |> Ash.Query.load(:rests?)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{rests?: true}} when not may_rest? -> {:error, :suite_id, rests()}
      {:ok, %{subject: subject}} -> {:ok, subject}
      _none -> :error
    end
  end

  defp subject(_id, _site_id, _may_rest?), do: :error

  defp rests,
    do: gettext("Its workflow is archived. Restore the workflow to add or change its cases.")
end
