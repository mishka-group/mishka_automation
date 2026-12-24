# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.Skips do
  @moduledoc """
  A workflow skips its runs while a connection it uses is refused (ADR 0020).

  ## Counting

  A run's call through a connection that the other side refuses (401 or 403), or that "Who may
  use it" refuses (`MishkaAutomation.Resources.Actions.Sign`, `:not_here` or `:unattended`),
  adds one to the workflow's streak of that connection (`refused/2`,
  `MishkaAutomation.RefusedStreak`). When the streak reaches the workflow's number
  (`MishkaAutomation.Settings.Defaults.refused_before_skip/1`: its own, else the site's, 3), the
  workflow keeps the flag (`:skip_runs`, `MishkaAutomation.Resources.Fragments.WorkflowSkips`)
  and the connection its `skipping_since`. From then on each start a trigger makes is kept as a
  `skipped` run that names the connection (`MishkaAutomation.Resources.Actions.Fire`).

  A call the other side takes clears the streaks only when the connection was refused before
  (`answered/1`, its `refused_at` or `skipping_since` is set on the row the call already read),
  so a call that goes well costs nothing more.

  Three answers are told apart (`verdict/1`). A 401 or 403 is a refusal. A 429, any 5xx and no
  answer at all say nothing about the secret: they neither add to a streak nor clear one, and
  leave the connection as it was. Every other answer is the other side taking the secret.

  ## Working again

  `cleared/1` deletes the connection's streaks, clears the flag of every workflow it skips and
  the connection's `skipping_since`. It runs on a passed "Test it", on a new secret saved, on a
  change of "Who may use it" (`MishkaAutomation.Resources.Changes.ConnectionSkips`), on a call
  the other side takes, and on the trial call the engine makes every 15 minutes while the
  connection skips runs (the connection's `:try_again`, an AshOban trigger; set it with
  `config :mishka_automation, MishkaAutomation.Connection.Skips, try_every_minutes: 15`).

  ## Skipping or waiting

  A workflow says what its starts do meanwhile (`while_refused`, #357, ADR 0065). `:skip`, the default,
  is all of the above. With `:wait` each start a trigger makes waits in the queue of
  `MishkaAutomation.Triggers.Waiting` (`held_for: :needs`) for the reason
  `MishkaAutomation.WaitReason.Connection`, and `cleared/1` lets them go on, the oldest first.

  A memory run (ADR 0017) counts and clears the same way (`MishkaAutomation.Memory.Connections`),
  and a memory workflow's trigger skips its start from the flag in the trigger cache
  (`MishkaAutomation.Memory.Fire`).

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :skipping]` (`skipping_event/0`) when a workflow
      begins to skip its runs, with the measurement `:count` and the metadata `:site_id`,
      `:workflow_id` and `:connection_id`.
    * `[:mishka_cms, :automation_connection, :working]` (`working_event/0`) when a connection's
      streaks and flags were cleared, with the measurement `:workflows` (how many stopped
      skipping) and the metadata `:site_id` and `:connection_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{Connection, RefusedStreak, WaitReason, Workflow}
  alias MishkaAutomation.Settings.Defaults

  @engine %{private: %{ash_oban?: true}}
  @skipping [:mishka_cms, :automation_connection, :skipping]
  @working [:mishka_cms, :automation_connection, :working]

  @doc "The telemetry event of a workflow that begins to skip its runs, see the moduledoc."
  @spec skipping_event() :: [atom()]
  def skipping_event, do: @skipping

  @doc "The telemetry event of a connection that works again, see the moduledoc."
  @spec working_event() :: [atom()]
  def working_event, do: @working

  @try_every Application.compile_env(:mishka_automation, [__MODULE__, :try_every_minutes], 15)

  @doc "How many minutes the engine waits between two trial calls of a connection that skips runs."
  @spec try_every_minutes() :: pos_integer()
  def try_every_minutes, do: @try_every

  @typedoc """
  The run a call was made for: its workflow, the run (its id, or a memory run's key; its tries
  count once) and whether it is a sandbox run (a builder Preview, which never counts).
  """
  @type run :: %{
          required(:workflow_id) => String.t() | nil,
          optional(:run) => String.t() | nil,
          optional(:sandbox) => boolean()
        }

  @doc """
  What the answer `status` (nil for no answer) says about a connection's secret: `:refused` for a
  401 or 403, `:unknown` for a 429, a 5xx and no answer, since the other side may not have looked
  at it, and `:taken` for any other.
  """
  @spec verdict(integer() | nil) :: :taken | :refused | :unknown
  def verdict(status) when status in [401, 403], do: :refused
  def verdict(status) when is_nil(status) or status == 429 or status >= 500, do: :unknown
  def verdict(_status), do: :taken

  @doc "Whether the other side refused the secret with `status`: nil when it does not say (`verdict/1`)."
  @spec refused?(integer() | nil) :: boolean() | nil
  def refused?(status) do
    case verdict(status) do
      :refused -> true
      :taken -> false
      :unknown -> nil
    end
  end

  @doc """
  After a call through `connection` for `run` answered `status` (nil for no answer): one more
  refusal (`refused/2`), `answered/1` when it was taken, and nothing when the answer says nothing
  about the secret (`verdict/1`).
  """
  @spec called(Connection.t(), run(), integer() | nil) :: :ok
  def called(connection, run, status) do
    case verdict(status) do
      :refused -> refused(connection, run)
      :taken -> answered(connection)
      :unknown -> :ok
    end
  end

  @doc """
  One more refusal of `connection` to the runs of `run`'s workflow: its streak grows by one, and
  when it reaches the workflow's number the workflow begins to skip its runs. A run counts once,
  however many times its step tries (the streak keeps the last run it counted), and a sandbox
  run never counts: a person trying a draft does not stop the live workflow's runs. Three writes
  at most, and only on a refusal.
  """
  @spec refused(Connection.t(), run()) :: :ok
  def refused(_connection, %{sandbox: true}), do: :ok
  def refused(_connection, %{workflow_id: nil}), do: :ok

  def refused(%Connection{} = connection, %{workflow_id: workflow_id} = run) do
    streak =
      RefusedStreak
      |> Ash.Changeset.for_create(
        :refused,
        %{workflow_id: workflow_id, connection_id: connection.id, run: run[:run]},
        tenant: connection.site_id,
        context: @engine,
        authorize?: false
      )
      |> Ash.create!(upsert?: true, upsert_identity: :one)

    workflow =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false, tenant: connection.site_id)
      |> Ash.Query.filter(id == ^workflow_id)
      |> Ash.Query.select([:id, :site_id, :refused_before_skip, :skipping_connection_id])
      |> Ash.read_one!(authorize?: false, tenant: connection.site_id)

    skip(workflow, connection, streak.count)
  end

  defp skip(%Workflow{skipping_connection_id: nil} = workflow, connection, count) do
    case count >= Defaults.refused_before_skip(workflow) do
      true -> skipping!(workflow, connection, count)
      false -> :ok
    end
  end

  defp skip(_skipping_or_gone, _connection, _count), do: :ok

  defp skipping!(workflow, connection, count) do
    workflow
    |> Ash.Changeset.for_update(
      :skip_runs,
      %{connection_id: connection.id, name: to_string(connection.name), count: count},
      authorize?: false,
      context: @engine
    )
    |> Ash.update!()

    if is_nil(connection.skipping_since) do
      connection
      |> Ash.Changeset.for_update(:skipping, %{}, authorize?: false, context: @engine)
      |> Ash.update!()
    end

    :telemetry.execute(@skipping, %{count: count}, %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      connection_id: connection.id
    })
  end

  @doc """
  A run's call through `connection` was taken: when the connection was refused before (its
  `refused_at` or `skipping_since`, on the row the call read), it works again (`cleared/1`).
  Nothing to read or write otherwise.
  """
  @spec answered(Connection.t()) :: :ok
  def answered(%Connection{refused_at: nil, skipping_since: nil}), do: :ok
  def answered(%Connection{} = connection), do: cleared(connection)

  @doc """
  What the starts of `workflow` wait for because of a refused connection, as
  `MishkaAutomation.Engine.Needs` names a need: the connection that is refused now, and one that older
  starts still wait for, so none that comes in between goes first. `[]` for a workflow that skips its
  starts. Read from its row alone.
  """
  @spec needs(map()) :: [String.t()]
  def needs(%{while_refused: :wait} = workflow) do
    now = for id <- List.wrap(workflow.skipping_connection_id), do: "connection:" <> id
    older = Enum.filter(workflow.waits_for, &String.starts_with?(&1, "connection:"))
    Enum.uniq(now ++ older)
  end

  def needs(_skips), do: []

  @doc """
  `connection` works again: its streaks are deleted, every workflow it skips starts runs again,
  and its own `skipping_since` is cleared. Three writes, each only of the rows it changes. The starts
  that waited for it go on (`MishkaAutomation.WaitReason.changed/0`).
  """
  @spec cleared(Connection.t()) :: :ok
  def cleared(%Connection{id: id, site_id: site_id}) do
    opts = [tenant: site_id, authorize?: false, context: @engine, return_errors?: true]

    RefusedStreak
    |> Ash.Query.filter(connection_id == ^id)
    |> Ash.bulk_destroy!(:destroy, %{}, opts ++ [strategy: [:atomic, :stream]])

    %{records: workflows} =
      Workflow
      |> Ash.Query.filter(skipping_connection_id == ^id)
      |> Ash.bulk_update!(
        :stop_skipping,
        %{},
        opts ++ [strategy: [:stream], return_records?: true, notify?: true]
      )

    Connection
    |> Ash.Query.filter(id == ^id and not is_nil(skipping_since))
    |> Ash.bulk_update!(:working, %{}, opts ++ [strategy: [:atomic, :stream], notify?: true])

    if Enum.any?(workflows || [], &(&1.waits_for != [])), do: :ok = WaitReason.changed()

    :telemetry.execute(@working, %{workflows: length(workflows || [])}, %{
      site_id: site_id,
      connection_id: id
    })
  end

  @doc """
  Why a start of a workflow was skipped: "The connection X was refused N times in a row." The
  workflow's `skipping_name` and `skipping_count`.
  """
  @spec note(map()) :: String.t()
  def note(%{skipping_name: name, skipping_count: count}),
    do:
      plain(
        "default",
        gettext_noop(
          ~s(.input {$count :number}\n.match $count\none {{The connection "{$name}" was refused once, so this start was skipped.}}\n* {{The connection "{$name}" was refused {$count} times in a row, so this start was skipped.}})
        ),
        name: name,
        count: count || 1
      )
end
