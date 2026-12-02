# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Journal do
  @moduledoc """
  The one writer of a run's journal and of its steps' logs (`MishkaAutomation.RunEvent`): the
  engine calls it, nothing else does.

      Journal.write(run, "run_started", message: "The run started.", meta: %{"sandbox" => true})
      Journal.write(run, "log", step_run: step_run, message: "GET https://example.com: 200")

  `run` is the `MishkaAutomation.Run` (or any map with its `id` and `site_id`). `opts`:

    * `:message` - the sentence the page shows (required)
    * `:step_run` - the step run whose log the line belongs to; without one it is a journal line
    * `:meta` - what else the line keeps, a map with string keys; never a secret

  The line is written in AshOban's private context, the only one `:write` allows, and broadcast on
  `automation:run_event:<run_id>`.

  ## Telemetry

    * `[:mishka_cms, :automation_journal, :written]` after a line is written, with the measurement
      `:count` (`1`) and the metadata `:run_id`, `:kind` and `:step_run_id`.
  """

  alias MishkaAutomation.RunEvent

  @written [:mishka_cms, :automation_journal, :written]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a line written, see the moduledoc."
  @spec written_event() :: [atom()]
  def written_event, do: @written

  @doc "Writes one line of `run`'s journal, or of a step's log with `step_run:` (see the moduledoc)."
  @spec write(map(), String.t(), keyword()) :: {:ok, RunEvent.t()} | {:error, term()}
  def write(%{id: run_id, site_id: site_id}, kind, opts) when is_binary(kind) do
    step_run_id = opts |> Keyword.get(:step_run) |> step_run_id()

    attributes = %{
      run_id: run_id,
      step_run_id: step_run_id,
      kind: kind,
      message: Keyword.fetch!(opts, :message),
      meta: Keyword.get(opts, :meta, %{})
    }

    RunEvent
    |> Ash.Changeset.for_create(:write, attributes, tenant: site_id, context: @engine)
    |> Ash.create()
    |> written(run_id, kind, step_run_id)
  end

  defp step_run_id(%{id: id}), do: id
  defp step_run_id(_none), do: nil

  defp written({:ok, _event} = written, run_id, kind, step_run_id) do
    :telemetry.execute(@written, %{count: 1}, %{
      run_id: run_id,
      kind: kind,
      step_run_id: step_run_id
    })

    written
  end

  defp written(error, _run_id, _kind, _step_run_id), do: error
end
