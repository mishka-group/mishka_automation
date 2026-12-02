# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayDelete do
  @moduledoc """
  When a workflow may be deleted for good (#56): at once when it never ran, and with runs only
  once it has been archived for 90 days, so its runs are kept as long as the site keeps them. It
  counts every run of the workflow, also the ones the person may not see, so it reads without
  authorization.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @days 90

  @doc "How many days a workflow with runs stays archived before it may be deleted."
  @spec days() :: pos_integer()
  def days, do: @days

  @impl true
  def validate(changeset, _opts, _context), do: check(changeset.data)

  @doc "Whether `workflow` may be deleted now: `:ok`, or the error with the sentence a person reads."
  @spec check(map()) :: :ok | {:error, keyword()}
  def check(workflow) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.exists?(tenant: workflow.site_id, authorize?: false)
    |> allowed?(workflow)
  end

  defp allowed?(false, _workflow), do: :ok

  defp allowed?(true, %{state: :archived, archived_at: %DateTime{} = at}) do
    case DateTime.diff(DateTime.utc_now(), at, :day) >= @days do
      true -> :ok
      false -> refused()
    end
  end

  defp allowed?(true, _workflow), do: refused()

  defp refused do
    {:error,
     field: :id,
     message:
       gettext("It has runs, so it must be archived first. It can be deleted 90 days after that.")}
  end
end
