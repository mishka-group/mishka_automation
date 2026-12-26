# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ToolsRunAlone do
  @moduledoc """
  The tools of an outside server the site let run alone, around each write of its row
  (`MishkaAutomation.Hub.Servers.Alone`, ADR 0046): before it, one with no mark yet gets the mark of
  the tool as the row lists it, so a choice made before there were marks stands on what the site had;
  after it, those the write changed are told about.

  An action that is one atomic update changes neither the address nor the tools, so it does nothing there.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Hub.Servers.Alone

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Changeset.before_transaction(fn changeset ->
      :ok = Alone.mark(changeset.data)
      changeset
    end)
    |> Changeset.after_transaction(fn
      changeset, {:ok, server} = done ->
        :ok = Alone.tell(changeset.data, server)
        done

      _changeset, not_done ->
        not_done
    end)
  end

  @impl true
  def atomic(changeset, _opts, _context), do: {:ok, changeset}
end
