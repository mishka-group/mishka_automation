# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.People.Sample do
  @moduledoc """
  What one person's page (#62) draws from a sample, because it needs the coding agents, which Automation
  has not yet: a person's own agent. It is shaped as the real one will be, so the page does not change
  when it is real. The `# TODO:` says what makes it real, and `TODO.md` lists it under "People".

  It is made from the person's id, so a person always shows the same one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc ~s("Own agent": the name of the person's paired machine, or nil.)
  # TODO: read the person's paired machine once the coding agents plugin pairs machines
  @spec agent(map()) :: String.t() | nil
  def agent(%{id: id}) do
    case rem(:erlang.phash2(id, 100), 3) do
      0 -> gettext("MacBook Pro · Claude Code")
      _other -> nil
    end
  end

  @doc "The words of the sample chip on a block, by what makes it real."
  @spec why(atom()) :: String.t()
  def why(:agent),
    do: gettext("Own agents come with the coding agents plugin. This is a sample.")
end
