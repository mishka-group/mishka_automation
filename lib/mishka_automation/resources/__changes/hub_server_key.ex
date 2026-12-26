# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubServerKey do
  @moduledoc """
  Seals an outside server's shared key (`MishkaAutomation.HubServer`'s `key` argument) with
  `MishkaAutomation.Hub.Servers.KeySignIn.seal/1` and keeps only its first letters in clear
  (`key_hint`), with when and by whom it changed. That the
  server refused the old one is forgotten (`refused_at`). No key given keeps the sealed one; a server
  that no longer signs in with a key forgets it.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers.KeySignIn

  @impl true
  def change(changeset, _opts, context) do
    case {Changeset.get_attribute(changeset, :auth), Changeset.get_argument(changeset, :key)} do
      {"key", key} when is_binary(key) and key != "" ->
        Changeset.force_change_attributes(changeset,
          sealed_key: KeySignIn.seal(key),
          key_hint: KeySignIn.hint(key),
          key_changed_at: DateTime.utc_now(),
          refused_at: nil,
          key_changed_by_id: context.actor && context.actor.id
        )

      {"key", _keep} ->
        changeset

      {_other, _key} ->
        Changeset.force_change_attributes(changeset, sealed_key: nil, key_hint: nil)
    end
  end
end
