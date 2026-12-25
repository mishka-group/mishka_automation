# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.OwnAgentFields do
  @moduledoc """
  Who does the work of a one-call AI step, as a guarded_struct fragment of its `Settings` (#40): the
  model of its job, a person's own coding agent, or one on the server (`MishkaAutomation.AI.OwnAgent`).

    * `work`: `api` (unless set), `mine`, or `server`, an agent the server runner starts;
    * `reach`: with `mine`, how the step gets there: `pull` (unless set), the person starts the agent, which
      takes it, or `push`, the runner on their machine starts it;
    * `machine`: with `mine`, the machine that does it, by its id (`MishkaAutomation.Coding.Machines.Named`);
      no other one takes it. `reach` and `agent` say nothing then. With `api` it is where the step ran
      before, so its page can put it back;
    * `agent`: with an agent, the coding agent it is for (`MishkaAutomation.Coding.Agent`); any
      without it;
    * `hours`: with an agent, how long the step waits for a machine; the site's own number without it;
    * `if_off`: with an agent, what happens then: `api` (unless set), the model of its job answers, or
      `stop`, the step fails and says so;
    * `trusted`: whether a machine with no strict sandbox may have the task of a run somebody outside
      started.
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :work, String.t(),
      derives: "sanitize(trim) validate(optional=[enum=String[api::mine::server]])",
      doc:
        "Who does the work: a model of the site (api), a person's own agent (mine), or an agent on the server (server); without it what the step's group says under its runs_on, else a model of the site."

    field :reach, String.t(),
      default: "pull",
      derives: "sanitize(trim) validate(enum=String[pull::push])",
      doc:
        "With an own agent: the person starts it (pull), or the runner on their machine (push)."

    field :machine, String.t(),
      derives: "sanitize(trim) validate(optional=[uuid])",
      doc: "With an own agent, the one machine that does it, by its id; any without it."

    field :agent, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc: "With an own agent, the coding agent it is for; any without it."

    field :hours, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=72])",
      doc: "With an own agent, how long it waits for a machine; the site's own number without it."

    field :if_off, String.t(),
      default: "api",
      derives: "sanitize(trim) validate(enum=String[api::stop])",
      doc: "With an own agent, what happens when no machine took it in time."

    field :trusted, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether a machine with no strict sandbox may have the task of a run somebody outside started."
  end
end
