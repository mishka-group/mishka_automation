# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fallbacks.Pipe do
  @moduledoc "The core fallback `pipe` (the default): the group's \"If it fails\" pipe; with none, the run fails with the group's error."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "pipe"
  @impl true
  def label, do: gettext("Take the If-it-fails pipe")
  @impl true
  def summary, do: gettext("Goes on along the group's failure pipe; with none, the run fails.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(_group, %{error_pipe: to}) when is_binary(to),
    do: %{steps: [], edges: [], entry: to}

  def compile(group, context), do: Parts.stop(group, context)
end

defmodule MishkaAutomation.Fallbacks.CarryOn do
  @moduledoc "The core fallback `carry_on`: goes on along the group's normal pipes, handing the failure on."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "carry_on"
  @impl true
  def label, do: gettext("Carry on")
  @impl true
  def summary, do: gettext("Goes on as if the group had ended, handing its failure on.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(_group, %{carry_on: to}) when is_binary(to), do: %{steps: [], edges: [], entry: to}

  def compile(group, _context) do
    done =
      Parts.made_step(group, "done", "caught", gettext("%{group}: carry on", group: group.name))

    %{steps: [done], edges: [], entry: done.id}
  end
end

defmodule MishkaAutomation.Fallbacks.Fail do
  @moduledoc "The core fallback `fail`: the run fails now, even when an \"If it fails\" pipe exists."
  @behaviour MishkaAutomation.Fallback
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def key, do: "fail"
  @impl true
  def label, do: gettext("Stop the run")
  @impl true
  def summary, do: gettext("The run fails with the group's error.")
  @impl true
  def settings, do: nil
  @impl true
  def compile(group, context), do: Parts.stop(group, context)
end
