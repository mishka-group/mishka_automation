# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ConnectionSkips do
  @moduledoc """
  A change of a `MishkaAutomation.Connection` after which the workflows that skip their runs for
  it start them again (ADR 0020, `MishkaAutomation.Connection.Skips.cleared/1`):

    * `on: :test`: its test (`:test`, `:master_test`, the engine's `:try_again`) was answered by
      the other side (the `connection_test` context of
      `MishkaAutomation.Resources.Changes.TestConnection`);
    * `on: :write`: a save (`:update`, `:master_update`) with a new secret, or a change of "Who
      may use it" (`who`, `project_ids`, `owner_id`, `unattended`).

  The connection's `skipping_since`, its streaks and the workflows' flags are cleared after the
  write, in its transaction.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Connection.Skips

  @fixes [:sealed_secret, :who, :project_ids, :owner_id, :unattended]

  @impl true
  def change(changeset, opts, _context) do
    Changeset.before_action(changeset, &cleared(&1, opts[:on]))
  end

  defp cleared(changeset, on) do
    case works?(changeset, on) do
      true ->
        Changeset.after_action(changeset, fn _changeset, connection ->
          :ok = Skips.cleared(connection)
          {:ok, %{connection | skipping_since: nil, tried_at: nil}}
        end)

      false ->
        changeset
    end
  end

  defp works?(changeset, :test),
    do: match?(%{outcome: :answered}, changeset.context[:connection_test])

  defp works?(changeset, :write),
    do: Enum.any?(@fixes, &Changeset.changing_attribute?(changeset, &1))
end
