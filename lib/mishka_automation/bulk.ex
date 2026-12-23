# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bulk do
  @moduledoc """
  One action done to many workflows in the background (#143, `MishkaAutomation.BulkWork`): start
  it, stop it, let it go on, take it back, and follow how far it is.

  A page changes a few workflows at once, inside its own process, as fast as before. More than
  `at_once/0` of them go here: the person may leave the page, the work goes on, and a server that
  stops in the middle loses and doubles nothing.

      {:ok, work} = Bulk.start(:pause, workflow_ids, %{}, user)
      {:ok, stopped} = Bulk.stop(work, user)
      {:ok, work} = Bulk.go_on(stopped, user)
      {:ok, back} = Bulk.undo(stopped, user)

  `kinds/0` are what it does: `:run_now`, `:pause`, `:resume`, `:archive` (`%{reason: text}`),
  `:lower_level` (`%{level: 1..4, reason: text}`) and `:move` (`%{project_id: id}`); `:unarchive`
  takes an archive back. Pause, resume and archive have an Undo; the Undo of an archive puts each
  workflow back in the state it had, live again too (`MishkaAutomation.Workflow.PutBack`).

  Whoever follows a person's works subscribes to `MishkaAutomation.Topics.bulk/1` and hears
  `{:bulk_moved, work_id}`: when one starts, stops, goes on, ends or is closed, and at most twice a second
  while it works.
  """

  alias MishkaAutomation.{BulkWork, Topics}
  alias MishkaAutomation.Settings.Defaults

  @undo %{pause: :resume, resume: :pause, archive: :unarchive}

  @typedoc "What a work does to each of its workflows."
  @type kind ::
          :run_now | :pause | :resume | :archive | :unarchive | :lower_level | :move

  @doc "What a bulk work may do."
  @spec kinds() :: [kind()]
  def kinds, do: [:run_now, :pause, :resume, :archive, :unarchive, :lower_level, :move]

  @doc """
  The most workflows a page changes at once itself (`workflows.bulk_at_once`, 50 by default); more
  of them are a work in the background.
  """
  @spec at_once() :: non_neg_integer()
  def at_once, do: Defaults.bulk_at_once()

  @doc "Starts `kind` with `params` on the workflows `ids`, in their order, as `user`."
  @spec start(kind(), [String.t()], map(), map()) :: {:ok, BulkWork.t()} | {:error, term()}
  def start(kind, ids, params, user) do
    BulkWork
    |> Ash.Changeset.for_create(
      :begin,
      %{kind: kind, params: params, workflow_ids: ids},
      opts(user)
    )
    |> Ash.create()
  end

  @doc "Stops `work`: the row it is at is finished, the rest is left as it was."
  @spec stop(BulkWork.t(), map()) :: {:ok, BulkWork.t()} | {:error, term()}
  def stop(work, user), do: update(work, :stop, user)

  @doc """
  Works on with a stopped `work`: only the workflows its stop came before, an undo's as any other's.
  """
  @spec go_on(BulkWork.t(), map()) :: {:ok, BulkWork.t()} | {:error, term()}
  def go_on(work, user), do: update(work, :go_on, user)

  @doc "Whether `work`, as `open/1` reads it, was stopped before it reached every workflow."
  @spec go_on?(BulkWork.t()) :: boolean()
  def go_on?(%{state: :stopped, not_reached: count}) when is_integer(count), do: count > 0
  def go_on?(_work), do: false

  @doc "Takes the finished `work` off its person's page."
  @spec close(BulkWork.t(), map()) :: {:ok, BulkWork.t()} | {:error, term()}
  def close(work, user), do: update(work, :close, user)

  @doc "Starts a work that takes `work` back: only the workflows it changed."
  @spec undo(BulkWork.t(), map()) :: {:ok, BulkWork.t()} | {:error, term()}
  def undo(work, user) do
    BulkWork
    |> Ash.Changeset.for_create(:undo, %{undo_of_id: work.id}, opts(user))
    |> Ash.create()
  end

  @doc "The kind that takes `kind` back, or nil when none does."
  @spec undo_kind(kind()) :: kind() | nil
  def undo_kind(kind), do: @undo[kind]

  @doc "Whether `work` may be taken back now: it ended, changed something and its kind has an Undo."
  @spec undo?(BulkWork.t()) :: boolean()
  def undo?(%{state: state, done: done, kind: kind, undo_of_id: undo_of}),
    do: state != :working and done > 0 and undo_of == nil and is_map_key(@undo, kind)

  @doc "The works of `user` they have not closed, the ones that work first, three at most: one query."
  @spec open(map()) :: [BulkWork.t()]
  def open(user) do
    BulkWork
    |> Ash.Query.for_read(:open, %{}, actor: user)
    |> Ash.read!()
  end

  @doc "Tells whoever follows the person of `work` that it moved."
  @spec moved(BulkWork.t()) :: :ok | {:error, term()}
  def moved(work),
    do:
      Phoenix.PubSub.broadcast(
        MishkaCmsCore.PubSub,
        Topics.bulk(work.user_id),
        {:bulk_moved, work.id}
      )

  @doc """
  The uniqueness of a work's `:go` jobs: one that has not begun yet. One that runs does not count, as
  the job of a server that is gone reads as running for half an hour; `beat_at` keeps two jobs from
  working on one work at the same time.
  """
  @spec one_job() :: keyword()
  def one_job,
    do: [
      period: :infinity,
      states: [:available, :scheduled, :retryable],
      keys: [:primary_key]
    ]

  defp update(work, action, user) do
    work
    |> Ash.Changeset.for_update(action, %{}, actor: user, tenant: work.site_id)
    |> Ash.update()
    |> told()
  end

  defp told({:ok, work}) do
    moved(work)
    {:ok, work}
  end

  defp told(refused), do: refused

  defp opts(user), do: [actor: user, tenant: user.site_id]
end
