# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMayWrite do
  @moduledoc """
  Refuses a client that only reads, by its own Read only or its MCP's
  (`MishkaAutomation.Hub.OnlyReads`): to trust it with what is live would do nothing now, and wake up
  unseen once it may write (ADR 0098).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.OnlyReads

  @impl true
  def validate(changeset, _opts, _context) do
    case OnlyReads.client?(changeset.data) do
      true ->
        {:error,
         field: :live_alone,
         message: gettext("This client only reads, so there is nothing to let it change.")}

      false ->
        :ok
    end
  end
end
