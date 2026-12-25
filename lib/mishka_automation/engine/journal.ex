# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Journal do
  @moduledoc """
  The one writer of a run's journal and of its steps' logs (`MishkaAutomation.RunEvent`): the
  engine calls it, and an extension for a line of its own kind (`"shop.refund"`, whose source in the
  Control room's log it names on `"automation:event:write"`, `MishkaAutomation.Run.LogSources`).

      Journal.write(run, "run_started", message: "The run started.", meta: %{"sandbox" => true})
      Journal.write(run, "log", step_run: step_run, message: "GET https://example.com: 200")

  `run` is the `MishkaAutomation.Run` (or any map with its `id` and `site_id`). `opts`:

    * `:message` - the sentence the page shows (required)
    * `:step_run` - the step run whose log the line belongs to; without one it is a journal line
    * `:meta` - what else the line keeps, a map with string keys; never a secret
    * `:at` - when it happened, for a line written after the fact (a model's answer); now without it
    * `:key` - makes the line one of its kind in its run: writing it again (a job run again after
      a crash) adds nothing, sends nothing and answers `{:ok, :kept}`

  The line is written in AshOban's private context, the only one `:write` allows, and broadcast on
  `automation:run_event:<run_id>`. A run's start or end tells the core's open activity logs too
  (`MishkaAutomation.Activity.written/1`).

  `write_many/2` writes several lines of one run in one insert (a step's log lines and its "done"
  line, `MishkaAutomation.Engine.Lines`): each is kept once by its key as above, and each new one
  is broadcast and counted as if written alone.

  `outside/3` writes a line of a site that belongs to no run, with what it is about:

      Journal.outside(site_id, "level_dropped", message: text, about: %{workflow_id: id})

  ## Telemetry

    * `[:mishka_cms, :automation_journal, :written]` after a line is written, with the measurement
      `:count` (`1`) and the metadata `:run_id`, `:kind` and `:step_run_id`.
  """

  require Ash.Expr

  import Ash.Expr, only: [expr: 1]

  alias MishkaAutomation.RunEvent

  @written [:mishka_cms, :automation_journal, :written]
  @engine %{private: %{ash_oban?: true}}

  @doc "The telemetry event of a line written, see the moduledoc."
  @spec written_event() :: [atom()]
  def written_event, do: @written

  @doc "Writes one line of `run`'s journal, or of a step's log with `step_run:` (see the moduledoc)."
  @spec write(map(), String.t(), keyword()) ::
          {:ok, RunEvent.t() | :kept} | {:error, term()}
  def write(run, kind, opts) when is_binary(kind) do
    case write_many(run, [{kind, opts}]) do
      {:ok, [event]} -> {:ok, event}
      {:ok, []} -> {:ok, :kept}
      error -> error
    end
  end

  @doc """
  Writes `lines` (`{kind, opts}`, the arguments of `write/3`) of `run` in one insert, in their
  order; answers the lines it added, none for a line whose key was already written. A trial of an
  eval suite (`trial_of_id`) keeps no journal: it is no run of the site, so no log says it.
  """
  @spec write_many(map(), [{String.t(), keyword()}]) ::
          {:ok, [RunEvent.t()]} | {:error, term()}
  def write_many(_run, []), do: {:ok, []}
  def write_many(%{trial_of_id: id}, _lines) when is_binary(id), do: {:ok, []}

  def write_many(%{id: run_id, site_id: site_id}, lines) when is_list(lines) do
    lines
    |> Enum.map(&attributes(run_id, &1))
    |> Ash.bulk_create(RunEvent, :write,
      tenant: site_id,
      context: @engine,
      upsert?: true,
      upsert_identity: :one_per_key,
      upsert_fields: [],
      upsert_condition: expr(false),
      return_records?: true,
      return_errors?: true,
      stop_on_error?: true,
      notify?: true,
      sorted?: true,
      transaction: false
    )
    |> written()
  end

  @doc """
  Writes a line of the site `site_id` that belongs to no run, `opts` as `write/3` takes them. `:about`
  names whose it is: `%{workflow_id:}` or `%{project_id:}`, whose members read it, or neither.
  """
  @spec outside(String.t(), String.t(), keyword()) :: {:ok, RunEvent.t()} | {:error, term()}
  def outside(site_id, kind, opts) when is_binary(site_id) and is_binary(kind) do
    with {:ok, [event]} <- write_many(%{id: nil, site_id: site_id}, [{kind, opts}]),
         do: {:ok, event}
  end

  defp attributes(run_id, {kind, opts}) when is_binary(kind) do
    about = Keyword.get(opts, :about, %{})

    line = %{
      run_id: run_id,
      step_run_id: opts |> Keyword.get(:step_run) |> step_run_id(),
      kind: kind,
      message: Keyword.fetch!(opts, :message),
      meta: Keyword.get(opts, :meta, %{}),
      key: Keyword.get(opts, :key),
      about_workflow_id: if(is_nil(run_id), do: about[:workflow_id]),
      about_project_id: if(is_nil(run_id), do: about[:project_id])
    }

    case opts[:at] do
      nil -> line
      at -> Map.put(line, :at, at)
    end
  end

  defp step_run_id(%{id: id}), do: id
  defp step_run_id(_none), do: nil

  defp written(%Ash.BulkResult{status: :success, records: events}) do
    Enum.each(events, fn event ->
      :ok = MishkaAutomation.Activity.written(event)

      :telemetry.execute(@written, %{count: 1}, %{
        run_id: event.run_id,
        kind: event.kind,
        step_run_id: event.step_run_id
      })
    end)

    {:ok, events}
  end

  defp written(%Ash.BulkResult{errors: [error | _rest]}), do: {:error, error}
end
