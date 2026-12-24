# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.NightNotice do
  @moduledoc """
  "Tell about a failure" of the nights (#334, design board Evals): `automation:evals:night` in the bell of
  whom the site picked (`MishkaAutomation.Evals.Night`, `tell`), once a person a night, through the core's
  notifications (`MishkaCmsCore.Notify`).

    * What is told: a suite whose run of the night got worse on an example, went under its bar, or could
      not run for a reason its night before did not have. A night with none of these tells nobody.
    * Who is told: `owner`, whoever owns the workflow of the suite, of their own suites alone; a part with
      no owner, such as Knowledge search, tells the site's owners. `site`, the site's owners (who holds all
      of Automation) of every one. `both`, the two, a site's owner once.

  Sent by `MishkaAutomation.Evals.FullRuns.Advance` as the full run of the night ends. It is a switch on
  the CMS's Settings page, for the site and for each person (`MishkaAutomation.Hooks.NoticeSettings`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{EvalFullRun, EvalRun}
  alias MishkaAutomation.Evals.Night
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Notify

  @type_key "automation:evals:night"
  @all "admin:dashboard:automation:*"
  @named 3

  @doc "The notice's type."
  @spec type() :: String.t()
  def type, do: @type_key

  @doc """
  Tells what fell in the night `full`; nothing for a full run a person started. One read, a second when a
  suite could not run, and one for the owners when both are told.
  """
  @spec tell(EvalFullRun.t()) :: :ok
  def tell(%{why: "night"} = full) do
    full
    |> fallen()
    |> letters(Night.of(full.site_id).tell)
    |> Enum.each(&send_to(&1, full.site_id))
  end

  def tell(_by_hand), do: :ok

  defp fallen(full) do
    runs =
      EvalRun
      |> Ash.Query.filter(full_run_id == ^full.id and why == "night")
      |> Ash.Query.load([:against, suite: [:workflow]])
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: full.site_id, authorize?: false)

    known = known(Enum.filter(runs, &(&1.state == :failed)), full)
    Enum.filter(runs, &fell?(&1, known))
  end

  defp fell?(%{state: :failed} = run, known), do: known[run.suite_id] != run.failure
  defp fell?(%{worse: worse}, _known) when worse > 0, do: true
  defp fell?(%{passed: false, against: %{passed: false}}, _known), do: false
  defp fell?(%{passed: passed}, _known), do: passed == false

  # Why each suite could not run in the night before, by suite.
  defp known([], _full), do: %{}

  defp known(failed, full) do
    EvalRun
    |> Ash.Query.filter(suite_id in ^Enum.map(failed, & &1.suite_id) and why == "night")
    |> Ash.Query.filter(inserted_at < ^full.inserted_at)
    |> Ash.Query.distinct(:suite_id)
    |> Ash.Query.distinct_sort(inserted_at: :desc)
    |> Ash.Query.select([:suite_id, :failure])
    |> Ash.read!(tenant: full.site_id, authorize?: false)
    |> Map.new(&{&1.suite_id, &1.failure})
  end

  ## Who hears what

  defp letters([], _tell), do: []
  defp letters(runs, :site), do: [{:site, runs}]

  defp letters(runs, :owner) do
    {parts, owned} = Enum.split_with(runs, &(owner(&1) == nil))
    if(parts == [], do: [], else: [{:site, parts}]) ++ to_owners(owned)
  end

  defp letters(runs, :both) do
    owned = Enum.reject(runs, &(owner(&1) == nil))
    all = owned |> Enum.map(&owner/1) |> Enum.uniq() |> site_owners()
    [{:site, runs} | owned |> Enum.reject(&(owner(&1) in all)) |> to_owners()]
  end

  defp to_owners(runs),
    do: runs |> Enum.group_by(&owner/1) |> Enum.map(fn {id, own} -> {{:user, id}, own} end)

  defp owner(%{suite: %{workflow: %{owner_id: id}}}), do: id
  defp owner(_part), do: nil

  # Those of `ids` who hold all of Automation, so the site's letter reaches them.
  defp site_owners([]), do: []

  defp site_owners(ids) do
    User
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Enum.filter(
      &(&1
        |> AccessPermissions.with_permissions()
        |> AccessPermissions.match?(%{}, permissions: [@all]))
    )
    |> Enum.map(& &1.id)
  end

  defp send_to({to, runs}, site_id) do
    Notify.deliver(
      %{
        type: @type_key,
        title: gettext_noop("Something got worse in the night"),
        body: runs |> Enum.take(@named) |> Enum.map_join(" ", &line/1) |> more(runs),
        icon: "hero-moon",
        severity: :warn,
        link: link(runs),
        source: "mishka_automation",
        metadata: %{"suite_ids" => Enum.map(runs, & &1.suite_id)}
      },
      audience(to) ++ [site_id: site_id]
    )
  end

  defp audience(:site), do: [tenant_permissions: @all]
  defp audience({:user, id}), do: [users: [id]]

  defp link([%{suite_id: id}]), do: Routes.eval_suite_path(id, "runs")
  defp link(_runs), do: Routes.evals_path(filter: "failing")

  defp line(%{state: :failed, failure: why, suite: suite}),
    do:
      plain("default", gettext_noop("{$name}: it could not run. {$why}"),
        name: name(suite),
        why: why || ""
      )

  defp line(%{worse: worse} = run) when worse > 0,
    do:
      plain("default", gettext_noop("{$name}: {$worse} got worse, {$passing} of {$cases} pass."),
        name: name(run.suite),
        worse: worse,
        passing: run.passing,
        cases: run.cases
      )

  defp line(run),
    do:
      plain("default", gettext_noop("{$name}: under its bar, {$passing} of {$cases} pass."),
        name: name(run.suite),
        passing: run.passing,
        cases: run.cases
      )

  defp name(%{workflow: %{name: name}}), do: name
  defp name(%{name: name}), do: name

  defp more(text, runs) when length(runs) <= @named, do: text

  defp more(text, runs),
    do:
      text <>
        " " <>
        plain("default", gettext_noop("And {$count} more."), count: length(runs) - @named)
end
