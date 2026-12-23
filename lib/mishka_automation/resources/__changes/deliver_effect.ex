# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DeliverEffect do
  @moduledoc """
  The body of an effect's `:deliver` job (`MishkaAutomation.Effect`): calls the `deliver/2` of the
  step type that asked for it (found by its `kind`, `MishkaAutomation.Plugins`) with its payload
  and `%{site_id:, run_id:, step_run_id:, key:, actor:}`, in the action's transaction, then marks it
  `delivered`. A row already delivered is left as it is. A delivery that answers `{:error, why}`
  fails the job, which Oban tries again; a type that is gone, or has no `deliver/2`, fails it
  too.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Plugins

  @delivered [:mishka_cms, :automation_effect, :delivered]

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      deliver(changeset, changeset.data, context.actor)
    end)
  end

  defp deliver(changeset, %{state: :pending} = effect, actor) do
    given =
      effect
      |> Map.take([:site_id, :run_id, :step_run_id, :key])
      |> Map.put(:actor, Origin.acting(actor, %{run_id: effect.run_id}))

    case delivered(Plugins.fetch(:step_types, effect.kind), effect.payload, given) do
      :ok ->
        :telemetry.execute(@delivered, %{count: 1}, %{
          site_id: effect.site_id,
          run_id: effect.run_id,
          kind: effect.kind
        })

        Ash.Changeset.force_change_attributes(changeset, %{
          state: :delivered,
          delivered_at: DateTime.utc_now(),
          error: nil
        })

      {:error, why} ->
        Ash.Changeset.add_error(changeset, why)
    end
  end

  defp deliver(changeset, _done, _actor), do: changeset

  defp delivered({:ok, module}, payload, given) do
    case function_exported?(module, :deliver, 2) do
      true -> module.deliver(payload, given)
      false -> {:error, gettext("This step type delivers no effect.")}
    end
  end

  defp delivered(:error, _payload, _given),
    do: {:error, gettext("The step type of this effect is gone.")}
end
