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

  A task that changes no code has no `repository`, no `base` and no `branch`, never one without the
  others. `models` are the models the agent may ask besides `model`, `prices` what each costs. No agent starts
  without `dollars`, the most it may cost.

  `test/fixtures/coding/envelope.json` at the root of this repository is one the site made. Work of the
  kind `check` has a shape of its own, `MishkaRunner.Check.Work`, and so has that of the kind `push`,
  `MishkaRunner.Push.Work`.
  """

  alias MishkaRunner.{Check, Push, Shape}

  # The token of the task goes there, so it is HTTPS, or this machine itself.
  @hub ~r{\A(https://[^\s@]+|http://(([a-z0-9-]+\.)*localhost|127\.0\.0\.1|\[::1\])(:\d+)?(/[^\s@]*)?)\z}

  @fields [
    machine: :id,
    task: :id,
    attempt: :count,
    kind: ["start", "resume"],
    session: {:maybe, :word},
    agent: :word,
    box: :word,
    model: {:maybe, :model},
    models: {:maybe, {:list, :model, 20}},
    prices:
      {:maybe,
       {:list,
        {:map,
         [
           model: :model,
           in: :money,
           out: :money,
           cache_read: {:maybe, :money},
           cache_write: {:maybe, :money}
         ]}, 21}},
    repository: {:maybe, ~r{\Ahttps://[^\s@]+\z}},
    base: {:maybe, ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/},
    branch: {:maybe, ~r/\A[a-z0-9]+([-\/][a-z0-9]+)*\z/},
    prompt: :text,
    minutes: :count,
    dollars: {:maybe, :money},
    hosts: {:list, :host, 200},
    hub: @hub,
    number: :word,
    ends: :count
  ]

  @enforce_keys Keyword.keys(@fields)
  defstruct @enforce_keys

  @typedoc "US dollars for 1M tokens of one model. A cached token without a price costs `in`, and writing one 2.5 times that."
  @type price :: %{
          model: String.t(),
          in: number(),
          out: number(),
          cache_read: number() | nil,
          cache_write: number() | nil
        }

  @type t :: %__MODULE__{
          machine: String.t(),
          task: String.t(),
          attempt: pos_integer(),
          kind: String.t(),
          session: String.t() | nil,
          agent: String.t(),
          box: String.t(),
          model: String.t() | nil,
          models: [String.t()],
          prices: [price()],
          repository: String.t() | nil,
          base: String.t() | nil,
          branch: String.t() | nil,
          prompt: String.t(),
          minutes: pos_integer(),
          dollars: number() | nil,
          hosts: [String.t()],
          hub: String.t(),
          number: String.t(),
          ends: pos_integer()
        }

  @type work :: t() | Check.Work.t() | Push.Work.t()

  @type refusal :: :unsigned | :unreadable | :other_machine | :late | :used

  @doc """
  The work in `sealed` (`body` and `signature`) for the machine of `pairing` at the unix second
  `now`. `used?` says whether a number was used before.
  """
  @spec open(map(), MishkaRunner.Pairing.t(), integer(), (String.t() -> boolean())) ::
          {:ok, work()} | {:error, refusal()}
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
  @spec read(String.t()) :: {:ok, work()} | {:error, :unreadable}
  def read(body) do
    with {:ok, given} <- JSON.decode(body),
         {:ok, work} <- work(given) do
      {:ok, work}
    else
      _unreadable -> {:error, :unreadable}
    end
  end

  defp work(%{"kind" => "check"} = given), do: Check.Work.read(given)
  defp work(%{"kind" => "push"} = given), do: Push.Work.read(given)

  defp work(given) do
    with {:ok, fields} <- Shape.read(given, @fields),
         true <- whole?(fields) do
      {:ok,
       struct!(__MODULE__, %{
         fields
         | models: fields.models || [],
           prices: fields.prices || []
       })}
    end
  end

  defp whole?(fields),
    do: Enum.count([:repository, :base, :branch], &fields[&1]) in [0, 3]
end
