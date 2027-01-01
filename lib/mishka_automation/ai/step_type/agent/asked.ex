# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Asked do
  @moduledoc """
  The mark of a turn whose model is being asked (#417, ADR 0105): the turn's row in the state `:calling`, written
  just before the call goes out, so an answer that was paid for and never kept leaves a trace.

  | The call | The mark |
  |---|---|
  | answered | becomes the turn, by its key |
  | was refused, failed, or has to wait for its provider | goes: nothing was lost (`lift/2`) |
  | was cut off with its process, by a deploy or a server that died | is found by the next piece (`found/2`) |

  A call that is cut off cannot be taken back, and no provider says what became of it. So the next piece asks again,
  and says so: one line in the step's log and the turn's `cut`, how many of its calls were cut off. Its usage
  row, whose cost is not known, is usually there already (`MishkaAutomation.Spend.Cut`); a server that
  died kept none, and then it is kept here. The mark waits in the state `:cut` for the new call.

  ## Telemetry

  `[:mishka_cms, :automation_ai, :asked_again]` for each call found cut off, with the measurement `:count` (how many
  of the turn) and the metadata `:site_id`, `:run_id`, `:step_id` and `:turn`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AgentTurn
  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.Spend.Cut
  alias MishkaAutomation.Usage

  @again [:mishka_cms, :automation_ai, :asked_again]
  @mark {__MODULE__, :mark}
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a call found cut off, see the moduledoc."
  @spec again_event() :: [atom()]
  def again_event, do: @again

  @doc """
  What a turn's call is told to do as it goes out (`on_asked` of `MishkaAutomation.AI.Call.turn/2`): write the mark of
  the turn `number` of the step of `context`, whose `:cut` says how many of its calls were cut off before.
  """
  @spec mark(map(), pos_integer()) :: (map() -> :ok)
  def mark(context, number) do
    fn asked ->
      context
      |> about(number)
      |> Map.merge(%{
        state: :calling,
        model: asked.model,
        provider: asked.provider,
        asked_with: %{"model_id" => asked.model_id}
      })
      |> save(context)
      |> then(&Process.put(@mark, &1))

      :ok
    end
  end

  @doc "The turn was kept in the mark's place."
  @spec kept() :: :ok
  def kept do
    Process.delete(@mark)
    :ok
  end

  @doc "Takes back the mark of a call that ended with no turn. Nothing for a piece that wrote none."
  @spec lift(map()) :: :ok
  def lift(context) do
    case Process.delete(@mark) do
      nil -> :ok
      %{cut: 0} = mark -> Ash.destroy!(mark, action: :take_back, context: @engine)
      %{turn: number} -> cut_off(context, number)
    end
  end

  @doc """
  The turns of `turns` that were kept, and how many calls of the next one were cut off. A mark still
  `:calling` is a call that was: a step has one piece at a time, and this is the next. `request` makes what its
  call was asked with (`MishkaAutomation.AI.Step.request/5`), for the usage row.
  """
  @spec found([AgentTurn.t()], map(), (pos_integer() -> map())) ::
          {[AgentTurn.t()], non_neg_integer()}
  def found(turns, context, request) do
    case Enum.split_with(turns, &(&1.state in [:calling, :cut])) do
      {[], kept} ->
        {kept, 0}

      {[%{state: :cut, cut: cut} | _], kept} ->
        {kept, cut}

      {[mark | _], kept} ->
        cut = mark.cut + 1
        :ok = paid(mark, cut, request)
        :ok = cut_off(Map.put(context, :cut, cut), mark.turn)
        told(mark, cut)
        {kept, cut}
    end
  end

  # The process beside the call keeps its row when only the call's own process was ended.
  defp paid(mark, cut, request) do
    suffix = Cut.suffix()

    Usage
    |> Ash.Query.filter(
      step_run_id == ^mark.step_run_id and turn == ^mark.turn and contains(key, ^suffix) and
        inserted_at >= ^mark.updated_at
    )
    |> Ash.exists?(tenant: mark.site_id, authorize?: false)
    |> case do
      true -> :ok
      false -> Call.cut_off(request.(mark.turn), mark.asked_with["model_id"], "again#{cut}")
    end
  end

  defp told(mark, cut) do
    :telemetry.execute(@again, %{count: cut}, %{
      site_id: mark.site_id,
      run_id: mark.run_id,
      step_id: mark.step_id,
      turn: mark.turn
    })
  end

  defp cut_off(context, number) do
    context |> about(number) |> Map.put(:state, :cut) |> save(context)
    :ok
  end

  defp about(context, number) do
    %{
      key: AgentTurn.key(context.run_id, context.step_id, context[:visit] || 1, number),
      run_id: context.run_id,
      step_run_id: context[:step_run_id],
      step_id: context.step_id,
      visit: context[:visit] || 1,
      turn: number,
      cut: context[:cut] || 0
    }
  end

  defp save(attrs, context) do
    AgentTurn
    |> Ash.Changeset.for_create(:save, attrs, tenant: context[:site_id], context: @engine)
    |> Ash.create!()
  end

  @doc "The line the step's log says for each of `turns` that was asked again, once by its key."
  @spec lines([AgentTurn.t()]) :: [map()]
  def lines(turns) do
    for %{cut: cut} = turn when cut > 0 <- turns do
      %{level: "warn", message: text(turn.turn), key: turn.key <> ":asked_again"}
    end
  end

  @doc "What a step's log says of a turn that was asked again."
  @spec text(pos_integer()) :: String.t()
  def text(number) do
    plain(
      "default",
      gettext_noop(
        "Turn {$number} was asked again: its call was cut off before the answer was kept, and may have been paid."
      ),
      number: number
    )
  end
end
