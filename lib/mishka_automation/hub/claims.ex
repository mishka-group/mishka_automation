# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Claims do
  @moduledoc """
  The claims of the hub's keyed calls (#273, ADR 0044, `MishkaAutomation.HubClaim`): the door
  (`MishkaAutomation.Hub.Call.run/4` with `key:`) starts one before a tool that changes something
  runs, and finishes it with the answer, so a second call of the same key answers the first one's
  result and runs nothing.

      case Claims.start(caller, tool, args, key) do
        {:ok, claim} -> …run the tool, then Claims.finish(claim, answer)
        {:done, answer} -> answer
        {:asked, call_id} -> …a person decides first, on that call's card
        :uncertain -> …it was started and its end is not known: it may have run
        :key_reused -> …the key stands for another person, tool or input
        :error -> …the claim could not be written: run nothing
      end

  A first call costs two writes (`start/5`, `finish/2`), a repeat the skipped insert and one read.

  A call that asks a person first claims its key as `:asked` and names the call that waits
  (`wait/2`). Its approval takes the claims that wait for it (`approved/1`, one update) before the
  tool runs, and finishes them as any other; one refused before its tool ran frees them (`free/1`).
  """

  import MishkaCmsCore.Localized, only: [plain: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.{Caller, Tool}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{HubCall, HubClaim}
  alias MishkaCmsCore.Settings

  @salt "mishka_automation hub claim result"
  @most 65_536
  @said 1_000

  @typedoc "The door's answer of a tool that ran: what a claim keeps."
  @type answer :: {:ok, map()} | {:failed, String.t()}

  @doc """
  The key an outside agent's own `key` is claimed under: its sign-in and its person come first,
  so two agents that both number their calls from one never meet, nor an agent and a run. Nil
  when it sent none, and for a caller of an open MCP, which only reads.
  """
  @spec of_client(Caller.t(), String.t() | nil) :: String.t() | nil
  def of_client(%Caller{open: true}, _key), do: nil
  def of_client(_caller, nil), do: nil

  def of_client(caller, key) when is_binary(key),
    do: "agent:#{caller.client_id}:#{Caller.user_id(caller)}:#{key}"

  @doc """
  Claims `key` on the caller's site for a call of `tool` with `args`, see the moduledoc: about to
  run (`:started`), or about to ask a person (`:asked`).
  """
  @spec start(Caller.t(), Tool.t(), map(), String.t(), :started | :asked) ::
          {:ok, HubClaim.t()}
          | {:done, answer()}
          | {:asked, String.t()}
          | :uncertain
          | :key_reused
          | :error
  def start(caller, tool, args, key, state \\ :started) do
    asked = %{
      key: key,
      tool: tool.name,
      user_id: Caller.user_id(caller),
      run_id: run_of(caller.origin),
      input_hash: hash(tool.name, args),
      state: state
    }

    HubClaim
    |> Ash.Changeset.for_create(:start, asked, tenant: caller.site_id, authorize?: false)
    |> Ash.create()
    |> claimed(asked, tool)
  end

  defp claimed({:ok, claim}, asked, tool) do
    same? = claim.user_id == asked.user_id and claim.input_hash == asked.input_hash

    case {Ash.Resource.get_metadata(claim, :upsert_skipped), same?, claim.state} do
      {true, false, _state} -> :key_reused
      {true, true, :asked} when is_binary(claim.call_id) -> {:asked, claim.call_id}
      {true, true, state} when state in [:asked, :started] -> :uncertain
      {true, true, :done} -> {:done, kept(claim, tool)}
      {_new, _same?, _state} -> {:ok, claim}
    end
  end

  defp claimed({:error, error}, _asked, tool) do
    Logger.warning(
      "[MishkaAutomation.Hub] a call of #{tool.name} was not run: its key could not be claimed: #{Raised.kinds(error)}"
    )

    :error
  end

  @doc "Names the asked call `call_id` the `claim` waits for."
  @spec wait(HubClaim.t(), String.t()) :: :ok
  def wait(claim, call_id) do
    claim
    |> Ash.Changeset.for_update(:wait, %{call_id: call_id}, opts(claim))
    |> Ash.update()
    |> settled(claim)
  end

  @doc """
  The claims that waited for the asked `call`, a person's yes given: each is `:started` from here,
  so a second call under its key runs nothing. `site_id` is its caller's: a claim stays on the site a
  key was sent to, whatever site the call names. One update, no row for a call that sent no key.
  """
  @spec approved(HubCall.t(), String.t()) :: [HubClaim.t()]
  def approved(%HubCall{} = call, site_id) do
    call
    |> waiting()
    |> Ash.bulk_update!(:run, %{},
      strategy: [:atomic],
      return_records?: true,
      tenant: site_id,
      authorize?: false
    )
    |> Map.fetch!(:records)
  end

  @doc "Frees the keys that waited on `site_id` for the asked `call`, refused before its tool ran."
  @spec free(HubCall.t(), String.t()) :: :ok
  def free(%HubCall{} = call, site_id) do
    call
    |> waiting()
    |> Ash.bulk_destroy!(:forget, %{},
      strategy: [:atomic],
      tenant: site_id,
      authorize?: false
    )

    :ok
  end

  defp waiting(%{id: id}), do: Ash.Query.filter(HubClaim, call_id == ^id and state == :asked)

  @doc """
  Keeps how the claimed call ended: `answer`, the door's own. A refusal ran no tool, so its claim
  is forgotten and the key is free. A claim that cannot be finished stays started, so a second
  call is told its end is not known and runs nothing.
  """
  @spec finish(HubClaim.t(), answer() | {:refused, term()}) :: :ok
  def finish(claim, {:refused, _reason}) do
    claim
    |> Ash.Changeset.for_destroy(:forget, %{}, opts(claim))
    |> Ash.destroy()
    |> settled(claim)
  end

  def finish(claim, {outcome, answer}) when outcome in [:ok, :failed] do
    claim
    |> Ash.Changeset.for_update(
      :finish,
      %{outcome: outcome, result: answer |> short() |> Settings.seal(@salt)},
      opts(claim)
    )
    |> Ash.update()
    |> settled(claim)
  end

  defp opts(claim), do: [tenant: claim.site_id, authorize?: false]

  defp settled({:error, error}, claim) do
    Logger.warning(
      "[MishkaAutomation.Hub] the claim of a call of #{claim.tool} was not finished (site #{claim.site_id}, claim #{claim.id}): #{Raised.kinds(error)}"
    )

    :ok
  end

  defp settled(_kept, _claim), do: :ok

  # An answer too long to keep keeps what names the record it made.
  defp short(answer) do
    case JSON.encode!(answer) do
      json when byte_size(json) <= @most -> json
      _long when is_map(answer) -> answer |> Map.take(["id", "made", "receipt"]) |> JSON.encode!()
      _long -> answer |> String.slice(0, @said) |> JSON.encode!()
    end
  end

  defp kept(%{outcome: outcome, result: sealed}, tool) do
    with json when is_binary(json) <- Settings.open(sealed, @salt),
         {:ok, answer} <- JSON.decode(json) do
      {outcome, answer}
    else
      _unreadable -> {outcome, unreadable(outcome, tool)}
    end
  end

  defp unreadable(:ok, tool), do: %{"made" => [ended(tool)]}
  defp unreadable(:failed, tool), do: ended(tool)

  defp ended(tool),
    do:
      plain(
        "default",
        gettext_noop(
          "The tool {$name} was called before, and what it answered can no longer be read."
        ),
        name: tool.name
      )

  # The same map, whatever its keys' order or a struct's type, as an agent sends it: JSON.
  defp hash(tool, args) do
    same = args |> JSON.encode!() |> JSON.decode!()
    :crypto.hash(:sha256, :erlang.term_to_binary({tool, same}, [:deterministic]))
  end

  defp run_of(%{run_id: run_id}), do: run_id
  defp run_of(%{"run_id" => run_id}), do: run_id
  defp run_of(_no_run), do: nil
end
