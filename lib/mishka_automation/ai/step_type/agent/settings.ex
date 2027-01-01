# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Settings do
  @moduledoc """
  What an Agent step asks (`ai.agent`, #260): the shared settings of every AI step
  (`MishkaAutomation.AI.StepType.CallFields`: the job or model, effort, instructions and skills;
  `MishkaAutomation.AI.StepType.PromptFields`: `prompt`, the goal, its `{{path}}` placeholders filled from the run), and:

    * `tools`: the MCP hub's tools it may use, by name (`automation_test:project:read`,
      `runs.read`, an outside server's `outside:<prefix>:<tool>`); a tool the run's person may
      not find on the run's site is never offered;
    * `ask_before`: tools of `tools` a person approves at every call, whatever the site's rules
      say;
    * `rounds`: the most model calls, 1 to 20 (6);
    * `max_tool_calls`: the most tool calls in all, 1 to 100 (20);
    * `max_minutes`: the most minutes its turns may take together, a wait for a person not
      counted, 1 to 120 (10);
    * `max_cost`: the most US dollars its model calls may cost together (0.01 or more; none unless set);
    * `answered_by`: who answers its tool cards, as a human step names them (`user:<id>`,
      `role:<name>`, `permission:<name>`); when empty the people the workflow names, else the
      run's person;
    * `timeout_hours`: how long a tool card waits, the site's own unless set;
    * `fields`: when set, the shape of its answer, as Extract takes it
      (`MishkaAutomation.AI.StepType.Extract`): the model ends by calling `give_answer` with
      them, and the step hands them on.
  """
  use GuardedStruct,
    fragments: [
      MishkaAutomation.AI.StepType.CallFields,
      MishkaAutomation.AI.StepType.PromptFields
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :tools, list(String.t()),
      default: [],
      derives:
        "sanitize(uniq) validate(list, max_len=40, each=[string, max_len=200, regex=^[a-z0-9_.:-]+$])",
      doc: "The MCP hub's tools it may use, by name."

    field :ask_before, list(String.t()),
      default: [],
      derives:
        "sanitize(uniq) validate(list, max_len=40, each=[string, max_len=200, regex=^[a-z0-9_.:-]+$])",
      doc: "The tools a person approves at every call."

    field :rounds, integer(),
      default: 6,
      derives: "validate(integer, min_len=1, max_len=20)",
      doc: "The most model calls."

    field :max_tool_calls, integer(),
      default: 20,
      derives: "validate(integer, min_len=1, max_len=100)",
      doc: "The most tool calls in all."

    field :max_minutes, integer(),
      default: 10,
      derives: "validate(integer, min_len=1, max_len=120)",
      doc: "The most minutes its turns take together, a wait for a person not counted."

    field :max_cost, number(),
      validator: {__MODULE__, :over_nothing},
      derives: "validate(optional=[number])",
      doc: "The most US dollars its model calls cost together."

    field :answered_by, list(String.t()),
      default: [],
      derives:
        "sanitize(uniq) validate(list, max_len=20, each=[string, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$])",
      doc:
        "Who answers its tool cards; when empty the people the workflow names, else the run's person."

    field :timeout_hours, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=720])",
      doc: "How long a tool card waits for an answer."

    sub_field :fields, list(struct()), structs: true, authorized_fields: true do
      field :name, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, max_len=60, regex=^[a-z][a-z0-9_]*$)"

      field :kind, String.t(),
        default: "text",
        derives:
          "sanitize(trim, downcase) validate(enum=String[text::number::whole_number::yes_no::date::list])"

      field :needed, boolean(), default: true, derives: "validate(boolean)"

      field :help, String.t(),
        default: "",
        derives: "sanitize(trim) validate(string, max_len=300)"

      field :most, integer(), derives: "validate(optional=[integer, min_len=1, max_len=20000])"

      field :choices, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])",
        doc: "The only answers a text may be, apart by commas; empty: any."
    end
  end

  @doc false
  # `min_len` takes whole numbers only, and a cap of nothing would stop the step before it asks.
  def over_nothing(field, value) when is_number(value) and value < 0.01,
    do: {:error, field, gettext("Most cost must be 0.01 or more. Leave it empty for no cap.")}

  def over_nothing(field, value), do: {:ok, field, value}
end
