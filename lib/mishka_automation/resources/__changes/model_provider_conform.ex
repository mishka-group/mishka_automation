# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelProviderConform do
  @moduledoc """
  What a provider's `:conform` job does (`MishkaAutomation.ModelProvider`): it fires
  `"automation:models:test"` (`MishkaAutomation.Events.model_test/0`) with `%{provider:,
  actor_id:, tested?: false}`, where the AI plugin runs the conformance test and keeps its outcome
  on the row, then ends the test (`testing_at` nil). When no plugin answered, the row says so.
  `:conform_failed`, the job's `on_error`, ends a test that raised with `failed: true`.

  The test makes model calls for many seconds, so the action runs outside a transaction and the
  work is in a `before_action`, never in the page that asked.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Events
  alias MishkaInstaller.Event.Hook

  @impl true
  def change(changeset, opts, _context) do
    case Keyword.get(opts, :failed, false) do
      true ->
        ended(
          changeset,
          plain("default", gettext_noop("The test stopped on an error. Test it again."), [])
        )

      false ->
        Changeset.before_action(changeset, &tested/1)
    end
  end

  defp tested(%{data: provider} = changeset) do
    data = %{provider: provider, actor_id: provider.tested_by_id, tested?: false}

    case Hook.call(Events.model_test(), data) do
      %{tested?: true} ->
        changeset
        |> Changeset.force_change_attribute(:testing_at, nil)
        |> Changeset.force_change_attribute(:testing_models, nil)

      _none ->
        ended(
          changeset,
          plain("default", gettext_noop("No plugin tests model providers now."), [])
        )
    end
  end

  defp ended(changeset, sentence) do
    changeset
    |> Changeset.force_change_attribute(:testing_at, nil)
    |> Changeset.force_change_attribute(:testing_models, nil)
    |> Changeset.force_change_attribute(:last_test, %{
      "outcome" => "failed",
      "sentence" => sentence,
      "tested" => 0,
      "passed" => 0,
      "ended_at" => DateTime.to_iso8601(DateTime.utc_now())
    })
  end
end
