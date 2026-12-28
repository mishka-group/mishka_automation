# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayDelete do
  @moduledoc """
  When a workflow may be deleted for good (#56):

    * one that never ran, at once, in any state;
    * one with runs, only once it is archived, and then only after its site's wait, "Days an
      archived workflow with runs waits before it can be deleted" on the Settings page
      (`MishkaAutomation.Settings.Defaults.delete_after_days/1`, 90 unless the site sets it), so
      its runs are kept as long as the site keeps them;
    * a master and a full admin of Automation of the site delete an archived one at once, with
      its runs (`skips_wait?/1`): a master on All sites through `:master_destroy` (declared with
      `master: true`), a master in a site they picked and the site's full admin (who holds
      `admin:dashboard:automation:*`, or a CMS wildcard above it) through `:destroy`. The page
      asks them to type the workflow's name first. Everyone else keeps the wait.

  The runs go with the workflow: the delete first removes them through Run's `:drop_with_workflow`
  (`MishkaAutomation.Resources.Changes.DropRuns`), so open pages hear each run go, and what each
  run owns (its steps, journal, waits, branches and effects) references its parent with
  `on_delete: :delete`.

  As an action runs, it counts every run of the workflow, also the ones the person may not see, so
  it reads without authorization: one query. `check/2` takes the count a list already loaded
  (`run_count`), so a page that tells which rows may be deleted adds no query per row.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Localized

  @doc "How many days an archived workflow of `site_id` with runs waits before it may be deleted."
  @spec days(String.t() | nil) :: non_neg_integer()
  def days(site_id), do: Defaults.delete_after_days(site_id)

  @impl true
  def init(opts), do: {:ok, Keyword.take(opts, [:master])}

  @impl true
  def validate(changeset, opts, context) do
    workflow = changeset.data

    skips? =
      (opts[:master] == true and Scope.master?(context.actor)) or skips_wait?(context.actor)

    decide(workflow, counted(workflow), skips?)
  end

  @doc """
  Whether `actor` may delete `workflow` now: `:ok`, or the error with the sentence a person reads
  ("It has 12 runs. It can be deleted on 10 Mar."). A master may delete an archived one at once.
  Takes `workflow.run_count` when it is loaded, else counts its runs (one query).
  """
  @spec check(map(), map() | nil) :: :ok | {:error, keyword()}
  def check(workflow, actor \\ nil) do
    runs =
      case Map.get(workflow, :run_count) do
        count when is_integer(count) -> count
        _not_loaded -> counted(workflow)
      end

    decide(workflow, runs, skips_wait?(actor))
  end

  @doc """
  Whether `actor` deletes an archived workflow with runs at once: a master, on All sites or in a
  site they picked, or a holder of all of Automation on the site
  (`MishkaAutomation.People.Roster.owner?/1`).
  """
  @spec skips_wait?(map() | nil) :: boolean()
  def skips_wait?(nil), do: false
  def skips_wait?(actor), do: MishkaAutomation.People.Roster.owner?(actor)

  @doc """
  The day `workflow`, archived, may be deleted by a site's admin: its `archived_at` and its site's
  wait, `nil` when it is not archived.
  """
  @spec from(map()) :: Date.t() | nil
  def from(%{archived_at: %DateTime{} = at, site_id: site_id}),
    do: at |> DateTime.add(days(site_id), :day) |> SiteClock.local(site_id) |> DateTime.to_date()

  def from(_workflow), do: nil

  defp counted(workflow) do
    MishkaAutomation.Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.count!(tenant: workflow.site_id, authorize?: false)
  end

  defp decide(_workflow, 0, _master?), do: :ok

  defp decide(%{state: :archived, archived_at: %DateTime{}}, _runs, true), do: :ok

  defp decide(%{state: :archived, archived_at: %DateTime{} = at} = workflow, runs, false) do
    case DateTime.diff(DateTime.utc_now(), at, :day) >= days(workflow.site_id) do
      true -> :ok
      false -> refused(waits(runs, from(workflow)))
    end
  end

  defp decide(workflow, _runs, _master?), do: refused(archive_first(workflow.site_id))

  defp waits(runs, date) do
    plain(
      "default",
      gettext_noop(
        ".input {$count :number}\n.match $count\none {{It has 1 run.}}\n* {{It has {$count} runs.}}"
      ),
      count: runs
    ) <>
      " " <>
      plain("default", gettext_noop("It can be deleted on {$date}."),
        date: Localized.date(date, :MMMd)
      )
  end

  defp archive_first(site_id) do
    plain(
      "default",
      gettext_noop(
        ".input {$count :number}\n.match $count\none {{It has runs, so it must be archived first. It can be deleted 1 day after that.}}\n* {{It has runs, so it must be archived first. It can be deleted {$count} days after that.}}"
      ),
      count: days(site_id)
    )
  end

  defp refused(message), do: {:error, field: :id, message: message}
end
