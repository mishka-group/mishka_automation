# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Check.Work do
  @moduledoc """
  One round of checks of what an agent handed in, as the site signed it (`MishkaRunner.Envelope`).

  | Field | What it is |
  |---|---|
  | `machine`, `task`, `attempt`, `round` | who checks which round of which try |
  | `repository`, `base` | where it starts: the address and the full hash of a commit |
  | `patch` | the size and the SHA-256 of what the agent handed in; the bytes come from the site |
  | `setup` | shell lines run once before the checks, such as fetching packages |
  | `checks` | each with its `key`, the shell line it `run`s, the `seconds` it has, and `needs`: a line that fails when the repository has no such tool |
  | `first` | the key of the check that also runs on the first commit alone, or nothing |
  | `minutes` | how long all of it may take |
  | `hosts` | the only names the setup and the checks may reach (`MishkaRunner.Door`) |
  | `number`, `ends` | as in the envelope |
  """

  alias MishkaRunner.Shape

  @fields [
    machine: :id,
    task: :id,
    attempt: :count,
    round: :count,
    box: :word,
    repository: ~r{\Ahttps://[^\s@]+\z},
    base: ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/,
    patch: {:map, sha256: ~r/\A[0-9a-f]{64}\z/, bytes: :count},
    setup: {:list, :text, 10},
    checks: {:list, {:map, key: :word, run: :text, needs: {:maybe, :text}, seconds: :count}, 50},
    first: {:maybe, :word},
    minutes: :count,
    hosts: {:list, :host, 200},
    number: :word,
    ends: :count
  ]

  @enforce_keys Keyword.keys(@fields)
  defstruct @enforce_keys

  @type check :: %{
          key: String.t(),
          run: String.t(),
          needs: String.t() | nil,
          seconds: pos_integer()
        }

  @type t :: %__MODULE__{
          machine: String.t(),
          task: String.t(),
          attempt: pos_integer(),
          round: pos_integer(),
          box: String.t(),
          repository: String.t(),
          base: String.t(),
          patch: %{sha256: String.t(), bytes: pos_integer()},
          setup: [String.t()],
          checks: [check()],
          first: String.t() | nil,
          minutes: pos_integer(),
          hosts: [String.t()],
          number: String.t(),
          ends: pos_integer()
        }

  @doc "The work in `given`, the decoded JSON."
  @spec read(term()) :: {:ok, t()} | :error
  def read(given),
    do: with({:ok, fields} <- Shape.read(given, @fields), do: {:ok, struct!(__MODULE__, fields)})
end
