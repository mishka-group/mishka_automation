# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Push.Work do
  @moduledoc """
  One round of what an agent handed in that goes to the code host, as the site signed it once a person said
  yes (`MishkaRunner.Envelope`).

  | Field | What it is |
  |---|---|
  | `machine`, `task`, `attempt`, `round` | who pushes which round of which try |
  | `repository`, `base`, `branch` | the address, the full hash of the commit it starts from, and the new branch |
  | `patch` | the size and the SHA-256 of what the agent handed in; the bytes come from the site |
  | `tree` | the hash of the files the checks passed on |
  | `box`, `minutes` | where the commits are made, and how long all of it may take |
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
    branch: ~r/\Aauto\/(?=.{1,200}\z)[a-z0-9]+([-\/][a-z0-9]+)*\z/,
    patch: {:map, sha256: ~r/\A[0-9a-f]{64}\z/, bytes: :count},
    tree: ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/,
    minutes: :count,
    number: :word,
    ends: :count
  ]

  @enforce_keys Keyword.keys(@fields)
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          machine: String.t(),
          task: String.t(),
          attempt: pos_integer(),
          round: pos_integer(),
          box: String.t(),
          repository: String.t(),
          base: String.t(),
          branch: String.t(),
          patch: %{sha256: String.t(), bytes: pos_integer()},
          tree: String.t(),
          minutes: pos_integer(),
          number: String.t(),
          ends: pos_integer()
        }

  @doc "The work in `given`, the decoded JSON."
  @spec read(term()) :: {:ok, t()} | :error
  def read(given),
    do: with({:ok, fields} <- Shape.read(given, @fields), do: {:ok, struct!(__MODULE__, fields)})
end
