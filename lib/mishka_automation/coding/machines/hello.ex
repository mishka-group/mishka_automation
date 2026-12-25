# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Hello do
  @moduledoc """
  What a runner says of its machine when it pairs and at every call of its door. It comes from
  outside, so a key nobody named is refused and every list has a size. Only `version` has to be
  there: a runner older than a field leaves it out, and is heard as before.
  `test/fixtures/coding/hello.json` is one both sides are tested against.

  | Field | What it is |
  |---|---|
  | `version` | of the runner |
  | `agents`, `boxes` | the keys of the agents it found and of the boxes it can start |
  | `programs` | for an `agent` the `version` of its program in the box, the `model` its settings name and whether it has that model's `key`, never the key itself |
  | `reach` | for a `box` what an agent in it reaches: `nothing`, or `listed`, its model and the hosts of the work |
  | `sessions` | the tries of tasks it has open, by `task` and `attempt` |
  | `checks` | the rounds of checks it runs |
  | `pushes` | the addresses of the repositories the owner of the machine lets it push to; none unless they named them |
  | `done` | the ids of the orders it carried out (`MishkaAutomation.Coding.Order`), until the site sends them no more |
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :version, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=40, regex=^[0-9A-Za-z.+-]+$)"

    field :agents, list(String.t()),
      default: [],
      derives: "validate(list, max_len=20, each=[string, not_empty, max_len=80])"

    field :boxes, list(String.t()),
      default: [],
      derives: "validate(list, max_len=20, each=[string, not_empty, max_len=80])"

    sub_field :programs, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=20)" do
      field :agent, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"

      field :version, String.t(),
        derives: "validate(optional=[string, max_len=40, regex=^[0-9A-Za-z.+-]+$])"

      field :model, String.t(),
        derives: "validate(optional=[string, max_len=200, regex=^[A-Za-z0-9][A-Za-z0-9_.:/@-]*$])"

      field :key, boolean(), default: false, derives: "validate(boolean)"
    end

    sub_field :reach, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=20)" do
      field :box, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"
      field :to, String.t(), enforce: true, derives: "validate(enum=String[nothing::listed])"
    end

    field :pushes, list(String.t()),
      default: [],
      derives: "validate(list, max_len=50, each=[string, max_len=500, regex=^https://[^\\s@]+$])"

    field :done, list(String.t()),
      default: [],
      derives: "validate(list, max_len=50, each=[string, not_empty, max_len=100])"

    sub_field :sessions, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=32)" do
      field :task, String.t(), enforce: true, derives: "validate(uuid)"
      field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    end

    sub_field :checks, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=32)" do
      field :task, String.t(), enforce: true, derives: "validate(uuid)"
      field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
      field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    end
  end
end
