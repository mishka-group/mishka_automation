# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Heard do
  @moduledoc """
  What a change heard by the Evals page moves (#329): the rows to read again (`rows`), a row that may
  be new (`come`), and whether the numbers at the top are counted again (`numbers?`) and the whole
  table (`table?`).

  A run that only goes on moves its own row and the strip, not the numbers: with many examples it is
  heard often. A workflow counts when it is made, removed or renamed, or its steps change, since it
  has a suite as long as it has an AI step; its suite goes with it in the database, unheard. The
  suites of the parts and the workflows are made many at once, so the table is read again for them;
  one a person made comes in at the top by itself.
  """

  alias MishkaAutomation.{EvalCase, EvalFullRun, EvalRun, EvalSuite, Workflow}

  @asks [:ask, :master_ask, :asked, :unasked, :changed, :begun]
  @workflow [:name, :state, :step_types]

  @typedoc "What the changes since the last read move."
  @type t :: %{
          rows: MapSet.t(String.t()),
          come: MapSet.t(String.t()),
          numbers?: boolean(),
          table?: boolean()
        }

  @doc "Nothing heard."
  @spec none() :: t()
  def none, do: %{rows: MapSet.new(), come: MapSet.new(), numbers?: false, table?: false}

  @doc "`heard` with what the broadcast `message` moves."
  @spec add(t(), Phoenix.Socket.Broadcast.t()) :: t()
  def add(heard, %{payload: %Ash.Notifier.Notification{} = notification}),
    do: moved(heard, notification)

  def add(heard, _message), do: heard

  defp moved(heard, %{resource: EvalRun, data: run}),
    do: heard |> row(run.suite_id) |> numbers(run.state != :running)

  defp moved(heard, %{resource: EvalCase, data: kase}),
    do: heard |> row(kase.suite_id) |> numbers(true)

  defp moved(heard, %{resource: EvalSuite, action: %{type: :create}, data: %{kind: :made} = suite}),
       do: heard |> Map.update!(:come, &MapSet.put(&1, suite.id)) |> numbers(true)

  defp moved(heard, %{resource: EvalSuite, action: %{type: :create}}), do: whole(heard)

  defp moved(heard, %{resource: EvalSuite, action: action, data: suite}),
    do: heard |> row(suite.id) |> numbers(action.name not in @asks)

  defp moved(heard, %{resource: EvalFullRun}), do: heard

  defp moved(heard, %{resource: Workflow, action: %{type: :update}, changeset: changeset}) do
    case Enum.any?(@workflow, &is_map_key(changed(changeset), &1)) do
      true -> whole(heard)
      false -> heard
    end
  end

  defp moved(heard, %{resource: Workflow}), do: whole(heard)
  defp moved(heard, _other), do: heard

  defp changed(%{attributes: attributes}), do: attributes
  defp changed(_none), do: %{}

  defp row(heard, id), do: Map.update!(heard, :rows, &MapSet.put(&1, id))
  defp numbers(heard, again?), do: %{heard | numbers?: heard.numbers? or again?}
  defp whole(heard), do: %{heard | numbers?: true, table?: true}
end
