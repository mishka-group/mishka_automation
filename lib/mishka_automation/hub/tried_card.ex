# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.TriedCard do
  @moduledoc """
  The card of a call a person tried on a page (`tried_on` of `MishkaAutomation.Hub.Call.run/4`).
  An outside agent looks again on its own, so its card waits for hours; a tried call runs only in
  the window that asked, so its card lives as long as that window:

    * `watch/2` starts a small process beside the page that asked;
    * the page says `settled/1` once it has drawn the answer, and nothing more happens;
    * when the page says `left/1` (its box was closed or went on to another call), or its process
      ends (the tab was closed, the person opened another page), the card ends as `taken_back`
      with `"window_closed"` in its `decision`, and its call's row says `window_closed`. Nobody can
      answer it any more, so no yes changes something long after.

  A yes given just before the window closed, whose call the page had not taken yet, runs nothing
  either: the page and this process take the call by the same `:claim`, so one of them has it.

  A node that stops ends no card: a yes to one left behind runs nothing, since only the page that
  asked runs its call. It ends when its time comes.
  """

  require Ash.Query

  alias MishkaAutomation.Hub.{Call, Tool}
  alias MishkaAutomation.{HubCall, Wait}

  @doc "Watches the calling process for the card `card_id` it waits for: the process beside it."
  @spec watch(String.t(), String.t()) :: pid()
  def watch(card_id, site_id) when is_binary(card_id) and is_binary(site_id) do
    page = self()

    {:ok, beside} =
      Task.Supervisor.start_child(Tool.tasks(), fn ->
        with :closed <- page |> Process.monitor() |> wait(), do: close(card_id, site_id)
      end)

    beside
  end

  @doc "The page has the answer: its card needs no watching any more."
  @spec settled(pid()) :: :ok
  def settled(beside), do: tell(beside, :settled)

  @doc "The page waits for the card no longer: it ends."
  @spec left(pid()) :: :ok
  def left(beside), do: tell(beside, :closed)

  defp tell(beside, word) do
    send(beside, {__MODULE__, word})
    :ok
  end

  defp wait(ref) do
    receive do
      {__MODULE__, word} -> word
      {:DOWN, ^ref, :process, _page, _reason} -> :closed
    end
  end

  defp close(card_id, site_id) do
    call =
      HubCall
      |> Ash.Query.filter(card_id == ^card_id)
      |> Ash.read_first!(authorize?: false, tenant: site_id)

    Wait
    |> Ash.get!(card_id, authorize?: false, tenant: site_id)
    |> Ash.Changeset.for_update(:window_closed, %{}, authorize?: false, tenant: site_id)
    |> Ash.update()
    |> case do
      {:ok, _ended} -> Call.ended(call, :window_closed)
      {:error, _answered_or_ended} -> Call.unclaimed(call)
    end
  end
end
