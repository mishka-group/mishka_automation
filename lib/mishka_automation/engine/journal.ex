# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Journal do
  @moduledoc """
  The one writer of a run's journal and of its steps' logs (`MishkaAutomation.RunEvent`): the
  engine calls it, nothing else does.

      Journal.write(run, "run_started", message: "The run started.", meta: %{"sandbox" => true})
      Journal.write(run, "log", step_run: step_run, message: "GET https://example.com: 200")

  `run` is the `MishkaAutomation.Run` (or any map with its `id` and `site_id`). `opts`:

    * `:message` - the sentence the page shows (required)
    * `:step_run` - the step run whose log the line belongs to; without one it is a journal line
    * `:meta` - what else the line keeps, a map with string keys; never a secret
    * `:key` - makes the line one of its kind in its run: writing it again (a job run again after
      a crash) adds nothing, sends nothing and answers `{:ok, :kept}`

  The line is written in AshOban's private context, the only one `:write` allows, and broadcast on
  `automation:run_event:<run_id>`. A run's start or end tells the core's open activity logs too
  (`MishkaAutomation.Activity.written/1`).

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
  @spec write(map(), String.t(), keyword()) ::
          {:ok, RunEvent.t() | :kept} | {:error, term()}
  def write(%{id: run_id, site_id: site_id}, kind, opts) when is_binary(kind) do
    step_run_id = opts |> Keyword.get(:step_run) |> step_run_id()
    key = Keyword.get(opts, :key)

    attributes = %{
      run_id: run_id,
      step_run_id: step_run_id,
      kind: kind,
      message: Keyword.fetch!(opts, :message),
      meta: Keyword.get(opts, :meta, %{}),
      key: key
    }

    RunEvent
    |> Ash.Changeset.for_create(:write, attributes, tenant: site_id, context: @engine)
    |> Ash.create(once(key))
    |> kept()
    |> written(run_id, kind, step_run_id)
  end

  defp once(nil), do: []

  defp once(_key),
    do: [
      upsert?: true,
      upsert_identity: :one_per_key,
      upsert_fields: [],
      return_skipped_upsert?: true
    ]

  defp kept({:ok, %{__metadata__: %{upsert_skipped: true}}}), do: {:ok, :kept}
  defp kept(result), do: result

  defp step_run_id(%{id: id}), do: id
  defp step_run_id(_none), do: nil

  defp written({:ok, :kept} = kept, _run_id, _kind, _step_run_id), do: kept

  defp written({:ok, event} = written, run_id, kind, step_run_id) do
    :ok = MishkaAutomation.Activity.written(event)

    :telemetry.execute(@written, %{count: 1}, %{
      run_id: run_id,
      kind: kind,
      step_run_id: step_run_id
    })

    written
  end

  defp written(error, _run_id, _kind, _step_run_id), do: error
end
