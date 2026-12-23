# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Envelope do
  @moduledoc """
  One piece of work, as the site signed it. `open/4` reads nothing of the `body` before its Ed25519
  signature is right for the key the machine was paired with. Then the work must be for this machine,
  not too late, and not one it was given before:

  | Refused | Why |
  |---|---|
  | `:unsigned` | the signature is missing or wrong |
  | `:unreadable` | it is signed, and a field is missing or not what it should be |
  | `:other_machine` | another machine should do it |
  | `:late` | its end has passed |
  | `:used` | its number was used before |

  `test/fixtures/coding/envelope.json` at the root of this repository is one the site made.
  """

  @fields [
    machine: :id,
    task: :id,
    attempt: :count,
    kind: ["start", "resume"],
    session: {:maybe, :word},
    agent: :word,
    box: :word,
    repository: ~r{\Ahttps://[^\s@]+\z},
    base: ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/,
    branch: ~r/\A[a-z0-9]+([-\/][a-z0-9]+)*\z/,
    prompt: :text,
    minutes: :count,
    dollars: {:maybe, :money},
    hosts: :words,
    hub: ~r{\Ahttps?://[^\s@]+\z},
    number: :word,
    ends: :count
  ]

  @enforce_keys Keyword.keys(@fields)
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          machine: String.t(),
          task: String.t(),
          attempt: pos_integer(),
          kind: String.t(),
          session: String.t() | nil,
          agent: String.t(),
          box: String.t(),
          repository: String.t(),
          base: String.t(),
          branch: String.t(),
          prompt: String.t(),
          minutes: pos_integer(),
          dollars: number() | nil,
          hosts: [String.t()],
          hub: String.t(),
          number: String.t(),
          ends: pos_integer()
        }

  @type refusal :: :unsigned | :unreadable | :other_machine | :late | :used

  @doc """
  The work in `sealed` (`body` and `signature`) for the machine of `pairing` at the unix second
  `now`. `used?` says whether a number was used before.
  """
  @spec open(map(), MishkaRunner.Pairing.t(), integer(), (String.t() -> boolean())) ::
          {:ok, t()} | {:error, refusal()}
  def open(sealed, pairing, now, used?) do
    with {:ok, body} <- signed(sealed, pairing.public_key),
         {:ok, envelope} <- read(body),
         :ok <- if(envelope.machine == pairing.machine, do: :ok, else: {:error, :other_machine}),
         :ok <- if(now <= envelope.ends, do: :ok, else: {:error, :late}),
         :ok <- if(used?.(envelope.number), do: {:error, :used}, else: :ok),
         do: {:ok, envelope}
  end

  defp signed(%{"body" => body, "signature" => signature}, public_key)
       when is_binary(body) and is_binary(signature) do
    with {:ok, <<_::512>> = signature} <- Base.decode64(signature),
         true <- :crypto.verify(:eddsa, :none, body, signature, [public_key, :ed25519]) do
      {:ok, body}
    else
      _wrong -> {:error, :unsigned}
    end
  end

  defp signed(_sealed, _public_key), do: {:error, :unsigned}

  @doc "The work a `body` holds. Its signature was checked before, or it comes from our own folder."
  @spec read(String.t()) :: {:ok, t()} | {:error, :unreadable}
  def read(body) do
    with {:ok, %{} = given} <- JSON.decode(body),
         fields = Map.new(@fields, fn {name, _kind} -> {name, given[to_string(name)]} end),
         true <- Enum.all?(@fields, fn {name, kind} -> right?(kind, fields[name]) end) do
      {:ok, struct!(__MODULE__, fields)}
    else
      _unreadable -> {:error, :unreadable}
    end
  end

  defp right?({:maybe, _kind}, nil), do: true
  defp right?({:maybe, kind}, value), do: right?(kind, value)
  defp right?(:id, value), do: is_binary(value) and value =~ ~r/\A[0-9a-f-]{36}\z/
  defp right?(:word, value), do: is_binary(value) and value =~ ~r/\A\w[\w.:-]{0,199}\z/
  defp right?(:words, value), do: is_list(value) and Enum.all?(value, &right?(:word, &1))
  defp right?(:text, value), do: is_binary(value) and String.trim(value) != ""
  defp right?(:count, value), do: is_integer(value) and value > 0
  defp right?(:money, value), do: is_number(value) and value >= 0
  defp right?(choices, value) when is_list(choices), do: value in choices
  defp right?(%Regex{} = pattern, value), do: is_binary(value) and value =~ pattern
end
