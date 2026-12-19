# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubServerAddress do
  @moduledoc """
  Stores an outside server's `url` (`MishkaAutomation.HubServer`) with its host in ACE form
  (`MishkaCmsCore.Runtime.Idna.url/1`), so an admin may type `https://bücher.de/mcp` and the row
  holds `https://xn--bcher-kva.de/mcp`, the name the hub resolves, signs for and connects to.
  An address that is already ASCII is kept as typed.

  An address the conversion refuses is left as typed, so the validation that follows it
  (`MishkaAutomation.Resources.Validations.HubServerSetup`) names the reason once. It is the
  change before that validation in every action that takes the address.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaCmsCore.Runtime.Idna

  @impl true
  def change(changeset, _opts, _context) do
    with {:ok, url} when is_binary(url) <- Changeset.fetch_change(changeset, :url),
         {:ok, ascii} <- Idna.url(url) do
      Changeset.force_change_attribute(changeset, :url, ascii)
    else
      _unchanged_or_refused -> changeset
    end
  end
end
