# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines do
  @moduledoc """
  The machines of the coding agents (#71): pairing one with its code, and hearing a runner. What a
  person does to a machine is an action of `MishkaAutomation.CodingMachine`.

  ## A wrong code

  A wrong, used, late or foreign code is answered with the same words, and so is one of a machine of another
  person: they name every rule and never which one it was, so nobody learns whether a code exists. Wrong ones are counted for
  the site and for who sent them (`MishkaCmsCore.Runtime.States.RateLimitState`): whoever sent five
  in ten minutes is not heard again for the rest of them, and every fifth of a site ends every open
  code of that site, since six letters must not be guessed at leisure. A page then shows the
  machine as not paired, and a new code is one press away.

  ## Telemetry

    * `[:mishka_cms, :automation_coding, :paired]` a machine was paired, with the metadata
      `:site_id`, `:machine_id` and `:kind`;
    * `[:mishka_cms, :automation_coding, :wrong_code]` a code was not valid, with `:site_id` and
      `:burned`, whether it ended the open codes of the site.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines.{Code, Hello}
  alias MishkaAutomation.{CodingMachine, HubCall, Shapes}
  alias MishkaAutomation.Hooks.CodingTools
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @paired [:mishka_cms, :automation_coding, :paired]
  @wrong [:mishka_cms, :automation_coding, :wrong_code]
  @window to_timeout(minute: Code.minutes())
  @tries 5
  @hear_seconds 60
  @owned 5
  @use_days 7

  @typedoc "An agent's call of the hub: its site, its hub client and its person."
  @type caller :: %{
          site_id: String.t(),
          client_id: String.t() | nil,
          user_id: String.t() | nil
        }

  @doc "The telemetry event of a paired machine."
  @spec paired_event() :: [atom()]
  def paired_event, do: @paired

  @doc "The telemetry event of a code that was not valid."
  @spec wrong_event() :: [atom()]
  def wrong_event, do: @wrong

  @doc """
  Pairs the machine whose code is `code` with the agent of `caller`, or answers why not. A machine
  that has an owner is paired only by that person's own agent.
  """
  @spec pair_agent(caller(), String.t()) :: {:ok, CodingMachine.t()} | {:error, String.t()}
  def pair_agent(%{client_id: nil}, _code),
    do: {:error, gettext("Only an agent that is signed in to the hub can be paired.")}

  def pair_agent(%{site_id: site_id, client_id: client_id, user_id: user_id}, code) do
    case bound(site_id, client_id) do
      nil ->
        CodingMachine
        |> Ash.Query.filter(kind == :mcp and (is_nil(owner_id) or owner_id == ^user_id))
        |> take(site_id, client_id, code, :bind, %{hub_client_id: client_id})

      machine ->
        {:error, gettext("This agent is the machine \"{$name}\" already.", name: machine.name)}
    end
  end

  @doc """
  Pairs the runner that sent `code` from `address`: the machine, with its new key once in its
  metadata as `key` and the public key its work is signed with as `public_key`.
  """
  @spec pair_runner(String.t(), String.t(), String.t(), Hello.t()) ::
          {:ok, CodingMachine.t()} | {:error, String.t()}
  def pair_runner(site_id, address, code, %Hello{} = hello) do
    key = Code.key()
    key_hash = Code.key_hash(key)
    said = hello |> said() |> Map.put(:key_hash, key_hash)

    with {:ok, machine} <-
           CodingMachine
           |> Ash.Query.filter(kind in [:runner, :server])
           |> take(site_id, address, code, :exchange, said) do
      {public, _private} = Code.signing_pair(key_hash)
      {:ok, Ash.Resource.set_metadata(machine, %{key: key, public_key: Base.encode64(public)})}
    end
  end

  @doc "The live machine of `site_id` a runner's `key` belongs to, or nil. One read."
  @spec of_key(String.t(), String.t()) :: CodingMachine.t() | nil
  def of_key(site_id, key) do
    CodingMachine
    |> Ash.Query.for_read(:by_key, %{key_hash: Code.key_hash(key)}, authorize?: false)
    |> Ash.read_one!(tenant: site_id)
  end

  @doc """
  Notes that the runner of `machine` called. It is written once a minute, and at once when what the
  machine has changed, so a call every few seconds costs one read.
  """
  @spec heard(CodingMachine.t(), Hello.t()) :: {:ok, CodingMachine.t()} | {:error, term()}
  def heard(machine, %Hello{} = hello) do
    said = said(hello)

    case Map.take(machine, CodingMachine.said()) == said and fresh?(machine) do
      true ->
        {:ok, machine}

      false ->
        machine
        |> Ash.Changeset.for_update(:hear, said, tenant: machine.site_id, authorize?: false)
        |> Ash.update()
    end
  end

  defp said(hello) do
    hello
    |> Map.take(CodingMachine.said())
    |> Map.merge(%{programs: Shapes.to_data(hello.programs), reach: Shapes.to_data(hello.reach)})
  end

  defp fresh?(%{last_seen_at: nil}), do: false

  defp fresh?(%{last_seen_at: at}),
    do: DateTime.diff(DateTime.utc_now(), at, :second) < @hear_seconds

  @doc "How many machines of `site_id` are connected, and how many are idle. One query."
  @spec counts(String.t() | nil) :: %{connected: non_neg_integer(), idle: non_neg_integer()}
  def counts(nil), do: %{connected: 0, idle: 0}

  def counts(site_id) do
    counts =
      for state <- [:connected, :idle], do: {state, :count, query: [filter: [state: state]]}

    Ash.aggregate!(CodingMachine, counts, tenant: site_id, authorize?: false)
  end

  @doc "The live machine of `site_id` that `client_id`, a hub client, is, or nil. One read."
  @spec bound(String.t(), String.t()) :: CodingMachine.t() | nil
  def bound(site_id, client_id) do
    CodingMachine
    |> Ash.Query.filter(hub_client_id == ^client_id and is_nil(unpaired_at))
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc """
  The paired machines the person `owner_id` of `site_id` owns, by name, at most #{@owned}, as `user`
  reads them; nil for one who may not read machines, or while the site's coding agents are off. One
  query.
  """
  @spec owned(String.t(), String.t() | nil, map()) :: [CodingMachine.t()] | nil
  def owned(_owner_id, nil, _user), do: nil

  def owned(owner_id, site_id, user) do
    if AccessPermissions.match?(user, %{}, permissions: CodingMachine.readers()) and
         Coding.on?(site_id) do
      CodingMachine
      |> Ash.Query.filter(owner_id == ^owner_id and is_nil(unpaired_at) and not is_nil(paired_at))
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.Query.limit(@owned)
      |> Ash.Query.load([:state, :seen_at])
      |> Ash.read!(tenant: site_id, actor: user)
    end
  end

  @doc """
  What the key of `machine`'s agent was used for in the last `use_days/0` days besides coding tasks:
  how many calls, and when the last one was. One query, none for a machine without such a key.
  """
  @spec other_use(CodingMachine.t()) :: %{count: non_neg_integer(), at: DateTime.t() | nil}
  def other_use(%{hub_client_id: nil}), do: %{count: 0, at: nil}

  def other_use(%{hub_client_id: client_id, site_id: site_id}) do
    coding = Enum.map(CodingTools.tools(), & &1.name)

    HubCall
    |> Ash.Query.filter(
      client_id == ^client_id and tool not in ^coding and inserted_at > ago(^@use_days, :day)
    )
    |> Ash.aggregate!([{:count, :count}, {:at, :max, field: :inserted_at}],
      tenant: site_id,
      authorize?: false
    )
  end

  @doc "How many days back `other_use/1` looks."
  @spec use_days() :: pos_integer()
  def use_days, do: @use_days

  ## The code

  # One statement finds the open code and uses it up, so two calls with one code pair one machine.
  defp take(query, site_id, from, code, action, params) do
    with {:on, true} <- {:on, Coding.on?(site_id) and heard?(site_id, from)},
         %{status: :success, records: [machine]} <-
           query
           |> Ash.Query.filter(
             code_hash == ^Code.hash(code, site_id) and code_ends_at > now() and
               is_nil(unpaired_at)
           )
           |> Ash.bulk_update(action, params,
             tenant: site_id,
             authorize?: false,
             strategy: :atomic,
             return_records?: true,
             return_errors?: true,
             notify?: true
           ) do
      :telemetry.execute(@paired, %{count: 1}, %{
        site_id: site_id,
        machine_id: machine.id,
        kind: machine.kind
      })

      {:ok, machine}
    else
      {:on, false} -> {:error, refused(action)}
      _none -> wrong(site_id, from, action)
    end
  end

  defp heard?(site_id, from), do: RateLimitState.get(from_key(site_id, from), @window) < @tries

  defp wrong(site_id, from, action) do
    RateLimitState.inc(from_key(site_id, from), @window)
    burned? = rem(RateLimitState.inc("coding:code:" <> site_id, @window), @tries) == 0
    if burned?, do: burn(site_id)
    :telemetry.execute(@wrong, %{count: 1}, %{site_id: site_id, burned: burned?})
    {:error, refused(action)}
  end

  # The same words for every refusal: which rule it was is never said.
  defp refused(:bind),
    do:
      gettext(
        "This code does not work with this key. A code lives {$minutes} minutes and is used once, and the key must act as the person the machine belongs to. Make a new code on the page Coding agents. After {$tries} wrong codes, wait {$minutes} minutes.",
        minutes: Code.minutes(),
        tries: @tries
      )

  defp refused(:exchange),
    do:
      gettext(
        "This code does not work for this runner. A code lives {$minutes} minutes and is used once, for a machine with a runner. Make a new code on the page Coding agents. After {$tries} wrong codes, wait {$minutes} minutes.",
        minutes: Code.minutes(),
        tries: @tries
      )

  defp from_key(site_id, from), do: "coding:code:#{site_id}:#{from}"

  defp burn(site_id) do
    CodingMachine
    |> Ash.Query.filter(not is_nil(code_hash))
    |> Ash.bulk_update!(:burn, %{},
      tenant: site_id,
      authorize?: false,
      strategy: :atomic,
      notify?: true
    )
  end
end
