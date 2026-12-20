# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSourceRunNow do
  @moduledoc """
  What `MishkaAutomation.KnowledgeSource :run_now` does: a source that is off is refused ("It is
  off. Turn it on first."); one that is on comes due now and its job is queued
  (`AshOban.run_trigger/3`), so the drawer's Run it now does not wait for the scheduler.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(%{data: %{on: false}} = changeset, _opts, _context),
    do:
      Changeset.add_error(changeset, field: :on, message: gettext("It is off. Turn it on first."))

  def change(%{data: %{archived_at: %DateTime{}}} = changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :on, message: gettext("It was removed."))

  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.force_change_attribute(:next_run_at, DateTime.utc_now())
    |> Changeset.after_action(fn _changeset, source ->
      AshOban.run_trigger(source, :run, tenant: source.site_id)
      {:ok, source}
    end)
  end
end
