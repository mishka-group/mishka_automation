# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelProviderTest do
  @moduledoc """
  What `MishkaAutomation.ModelProvider :test` and `:master_test` do ("Test it"): a provider that is
  turned off, not connected, or already being tested is refused with a sentence, and so is a
  `models` argument that names a model that is not the provider's; otherwise it keeps when the
  test was asked (`testing_at`), by whom (`tested_by_id`) and, with `models`, the model rows it is
  limited to (`testing_models`, a model just added), and queues its `:conform` job
  (`AshOban.run_trigger/3`) once the row is written, so the test runs in the background and never
  in the page. One read, its key count, and one count of the models named.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Model, ModelProvider}
  alias MishkaAutomation.Resources.Calculations.ModelProviderState

  @impl true
  def change(%{data: provider} = changeset, _opts, context) do
    provider = Ash.load!(provider, [:key_count], authorize?: false, tenant: provider.site_id)

    case {ModelProviderState.state(provider), ModelProvider.testing?(provider)} do
      {:turned_off, _testing?} ->
        refused(changeset, gettext("It is turned off. Turn it on first, then test it."))

      {:not_connected, _testing?} ->
        refused(changeset, gettext("It is not connected yet. Add what it needs first."))

      {:connected, true} ->
        refused(changeset, gettext("The test is still running. It takes a few seconds."))

      {:connected, false} ->
        models = models(changeset)

        case its_own?(provider, models) do
          true -> asked(changeset, models, context)
          false -> refused(changeset, gettext("Pick a model of this provider."), :models)
        end
    end
  end

  defp asked(changeset, models, context) do
    changeset
    |> Changeset.force_change_attribute(:testing_at, DateTime.utc_now())
    |> Changeset.force_change_attribute(:tested_by_id, actor_id(context))
    |> Changeset.force_change_attribute(:testing_models, models)
    |> Changeset.after_action(fn _changeset, provider ->
      AshOban.run_trigger(provider, :conform, tenant: provider.site_id)
      {:ok, provider}
    end)
  end

  defp refused(changeset, message, field \\ :testing_at),
    do: Changeset.add_error(changeset, field: field, message: message)

  defp models(changeset) do
    case Changeset.get_argument(changeset, :models) do
      [_ | _] = ids -> Enum.uniq(ids)
      _every -> nil
    end
  end

  defp its_own?(_provider, nil), do: true

  defp its_own?(provider, ids) do
    Model
    |> Ash.Query.filter(id in ^ids and provider_id == ^provider.id)
    |> Ash.count!(authorize?: false, tenant: provider.site_id)
    |> then(&(&1 == length(ids)))
  end

  defp actor_id(%{actor: %{id: id}}), do: id
  defp actor_id(_context), do: nil
end
