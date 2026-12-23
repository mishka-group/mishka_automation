# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.Agent do
  @moduledoc """
  A run's answer for an agent over the MCP hub (#146): the generic action behind `runs.answer`
  (`MishkaAutomation.Hooks.HubTools`). An agent that started a run with `runs.start` asks it with
  the run's id: it waits up to `wait_seconds` for the answer, and an answer that is not there yet
  says `running` or `waiting`, so the agent asks again later (`MishkaAutomation.Run.Answer`).

  No policy here: the run is read as the person the agent acts for, on the call's site
  (`Run :read`, a master through the call's site), so who may not read a run gets no answer of it,
  the same "not found" as for a run that is not there.

  Its name starts with `read_`, so a read-only key may call it and it runs alone. A Lua script
  step never reaches it (`expose? false`): it would wait inside its own run.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [AshLua.Resource]

  lua do
    expose? false
  end

  actions do
    action :read_answer, :map do
      description "What a run answers whoever started it: result (answered, running, waiting, ended, failed or stopped) and answer, the values its Answer the caller step handed out, null until then. It waits up to wait_seconds; while result is running or waiting, ask again later."

      argument :id, :uuid, allow_nil?: false, description: "The run's id, as runs.start gave it."

      argument :wait_seconds, :integer,
        allow_nil?: false,
        default: 0,
        constraints: [min: 0, max: 25],
        description: "How long to wait for the answer; 0 answers where the run stands now."

      run MishkaAutomation.Resources.Actions.RunAnswer
    end
  end
end
