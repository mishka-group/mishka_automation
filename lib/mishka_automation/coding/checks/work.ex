# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Work do
  @moduledoc """
  One round of checks the site hands its server runner (#24): the repository at the commit the work
  started from, the size and the hash of what the agent handed in, and the checks to run on it. It is
  signed like the work of an agent (`MishkaAutomation.Coding.Envelope.seal/2`) and names no key and no
  credential. The bytes come from the runner's door, for the machine that has this round.

  | Field | What it is |
  |---|---|
  | `machine`, `task`, `attempt`, `round` | who checks which round of which try |
  | `box`, `hosts`, `minutes` | the box, the only names it may reach and how long all of it may take |
  | `repository`, `base` | the address, and the full hash of the commit the work started from |
  | `patch` | `sha256` and `bytes` of what was handed in |
  | `setup` | shell lines that run once before the checks |
  | `checks` | `key`, `run`, `needs` and `seconds` of each (`MishkaAutomation.Coding.Check`) |
  | `first` | the check that also runs on the first commit alone, or nothing |
  | `number`, `ends` | used once, and unix seconds after which it may not be started |

  `test/fixtures/coding/check.json` is one both sides are tested against.
  """

  use GuardedStruct

  @derive JSON.Encoder
  guardedstruct authorized_fields: true do
    field :kind, String.t(), default: "check", derives: "validate(equal=String::check)"
    field :machine, String.t(), enforce: true, derives: "validate(uuid)"
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :box, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"

    field :repository, String.t(),
      enforce: true,
      derives: "validate(string, max_len=500, regex=^https://[^\\s@]+$)"

    field :base, String.t(),
      enforce: true,
      derives: "validate(regex=^([0-9a-f]{40}|[0-9a-f]{64})$)"

    field :patch, map(), enforce: true, derives: "validate(map)"
    field :setup, list(String.t()), default: [], derives: "validate(list, max_len=10)"
    field :checks, list(map()), enforce: true, derives: "validate(list, not_empty, max_len=50)"
    field :first, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :minutes, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"

    field :hosts, list(String.t()),
      default: [],
      derives: "validate(list, max_len=200, each=[string, hostname])"

    field :number, String.t(), enforce: true, derives: "validate(string, min_len=16, max_len=100)"
    field :ends, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
  end
end
