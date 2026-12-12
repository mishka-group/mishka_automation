# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubKey do
  @moduledoc """
  Gives a `MishkaAutomation.HubClient` a new access key (`MishkaAutomation.Hub.Key`): its digest
  and prefix are written, and the clear key is put in the saved record's metadata as `token`,
  the only place it ever is.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Hub.Key

  @impl true
  def change(changeset, _opts, _context) do
    key = Key.new()

    changeset
    |> Ash.Changeset.force_change_attribute(:key_hash, Key.digest(key))
    |> Ash.Changeset.force_change_attribute(:prefix, Key.prefix(key))
    |> Ash.Changeset.after_action(fn _changeset, client ->
      {:ok, Ash.Resource.put_metadata(client, :token, key)}
    end)
  end
end
