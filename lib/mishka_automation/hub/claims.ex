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
        :uncertain -> …it was started and its end is not known: it may have run
        :key_reused -> …the key stands for another person, tool or input
        :error -> …the claim could not be written: run nothing
      end

  A first call costs two writes (`start/4`, `finish/2`), a repeat the skipped insert and one read.
  """

  import MishkaCmsCore.Localized, only: [plain: 3]
  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Hub.{Caller, Tool}
  alias MishkaAutomation.HubClaim
  alias MishkaCmsCore.Settings

  @salt "mishka_automation hub claim result"
  @most 65_536
  @said 1_000

  @typedoc "The door's answer of a tool that ran: what a claim keeps."
  @type answer :: {:ok, map()} | {:failed, String.t()}

  @doc "Claims `key` on the caller's site for a call of `tool` with `args`, see the moduledoc."
  @spec start(Caller.t(), Tool.t(), map(), String.t()) ::
          {:ok, HubClaim.t()} | {:done, answer()} | :uncertain | :key_reused | :error
  def start(caller, tool, args, key) do
    asked = %{
      key: key,
      tool: tool.name,
      user_id: Caller.user_id(caller),
      run_id: run_of(caller.origin),
      input_hash: hash(tool.name, args)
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
      {true, true, :started} -> :uncertain
      {true, true, :done} -> {:done, kept(claim, tool)}
      {_new, _same?, _state} -> {:ok, claim}
    end
  end

  defp claimed({:error, error}, _asked, tool) do
    Logger.warning(
      "[MishkaAutomation.Hub] a call of #{tool.name} was not run: its key could not be claimed: #{Exception.message(error)}"
    )

    :error
  end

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
      "[MishkaAutomation.Hub] the claim of a call of #{claim.tool} was not finished (site #{claim.site_id}, claim #{claim.id}): #{Exception.message(error)}"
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
