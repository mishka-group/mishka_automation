# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Terminal do
  @moduledoc """
  Runs eval suites from a terminal, for `mix automation.eval` (#43, #335) and the CI of a plugin.

  A suite is named by its id, its name or the key of what it tests (`automation.hub`), or by a plugin's
  package, which takes every suite that tests a part of the plugin or holds cases it ships. It is asked as
  "Run it now" on its page asks (`MishkaAutomation.EvalSuite :ask`): as a person, with their permissions and
  within its cap, and its run is on its page afterwards. That person is
  `MishkaAutomation.Receipts.Terminal.developer/1` unless `actor:` names another.

  The run is a job of the queue `:knowledge_eval`, so the host must run its Oban queues.
  """

  require Ash.Query

  alias MishkaAutomation.{EvalResult, EvalRun, EvalSuite, Plugins, Scope}
  alias MishkaAutomation.Evals.Provide
  alias MishkaAutomation.Helpers.SiteNamed
  alias MishkaAutomation.Receipts.Terminal
  alias MishkaAutomation.Workflow.States
  alias MishkaCmsCore.Runtime.States.SiteState

  # The marks a translated sentence puts around its values, which a terminal draws as boxes.
  @isolates ["\u2066", "\u2067", "\u2068", "\u2069"]
  @most 20

  @typedoc "What a suite's run gave: whether it `passed`, why it could not say (`error`), and the cases that did not pass."
  @type outcome :: %{
          suite: String.t(),
          subject: String.t(),
          passed: boolean(),
          passing: non_neg_integer(),
          cases: non_neg_integer(),
          cost: String.t() | nil,
          error: String.t() | nil,
          failed: [String.t()]
        }

  @doc """
  Runs the suites `named` on a site, one after the other, and answers each one's outcome, or `{:error, sentence}`
  when the site or a suite is not there. Options: `:site` (its host, frontend domain or id; the only site when
  left out), `:actor`, and `:asked`, called with each suite once its run waits.
  """
  @spec run([String.t()], keyword()) :: {:ok, [outcome()]} | {:error, String.t()}
  def run(named, opts \\ []) do
    with {:ok, site_id} <- site_id(opts[:site]),
         actor = opts[:actor] || Terminal.developer(site_id),
         {:ok, suites} <- suites(named, site_id, actor) do
      :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic(site_id))
      outcomes = Enum.map(suites, &one(&1, actor, opts[:asked] || fn _suite -> :ok end))
      :ok = Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic(site_id))
      {:ok, outcomes}
    end
  end

  defp topic(site_id), do: "automation:eval_run:#{site_id}:changed"

  defp site_id(nil) do
    case SiteState.get_active_sites() do
      [%{id: id}] -> {:ok, id}
      sites -> {:error, "This CMS has #{length(sites)} active sites. Name one with --site."}
    end
  end

  defp site_id(name), do: SiteNamed.id(name)

  defp suites([], _site_id, _actor), do: {:error, "Name a suite with --suite."}

  defp suites(named, site_id, actor) do
    _made = Provide.missing(site_id)
    there = there(site_id, actor)
    found = Map.new(named, &{&1, found(&1, there, site_id)})

    case Enum.find(named, &(found[&1] == [])) do
      nil -> {:ok, named |> Enum.flat_map(&found[&1]) |> Enum.uniq_by(& &1.id)}
      name -> {:error, "No suite here is named #{name}, and no plugin of that name has one."}
    end
  end

  defp there(site_id, actor) do
    EvalSuite
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(not rests?)
    |> Ash.Query.load([:shown_name, :cases_count])
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(page: false)
  end

  # A suite's own name goes before a package of the same one.
  defp found(name, there, site_id) do
    case Enum.filter(there, &(name in [&1.id, &1.subject, &1.shown_name])) do
      [] -> of_package(there, name, site_id)
      own -> own
    end
  end

  defp of_package(there, name, site_id) do
    subjects = keys(:eval_subjects, name)
    shipped = shipped(keys(:eval_sources, name), site_id)
    Enum.filter(there, &(&1.subject in subjects or &1.id in shipped))
  end

  defp keys(kind, package) do
    for module <- Plugins.all(kind),
        to_string(Application.get_application(module)) == package,
        do: Plugins.key(module)
  end

  defp shipped([], _site_id), do: []

  defp shipped(sources, site_id) do
    EvalSuite
    |> Ash.Query.filter(exists(cases, source in ^sources))
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.id)
  end

  defp one(suite, actor, asked) do
    since = DateTime.utc_now()

    case Scope.update(suite, :ask, %{}, actor) do
      {:ok, _suite} ->
        asked.(suite)
        suite |> ended(since) |> outcome(suite)

      {:error, error} ->
        could_not(suite, States.message(error))
    end
  end

  # Each change of a run of the site is announced after it is kept, so none is missed between two looks.
  defp ended(suite, since) do
    case newest(suite, since) do
      %{state: state} = run when state != :running ->
        run

      _none_or_running ->
        receive do
          %Phoenix.Socket.Broadcast{} -> ended(suite, since)
        end
    end
  end

  defp newest(suite, since) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and inserted_at >= ^since)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
  end

  defp outcome(%{state: :done, cases: 0}, suite), do: could_not(suite, "It has no case to run.")

  defp outcome(%{state: :done} = run, suite) do
    %{
      base(suite)
      | passed: run.passed == true,
        passing: run.passing,
        cases: run.cases,
        cost: run.cost && Decimal.to_string(run.cost, :normal),
        failed: if(run.passing < run.cases, do: failed(run), else: [])
    }
  end

  defp outcome(run, suite), do: could_not(suite, run.failure || "It was stopped.")

  defp failed(run) do
    EvalResult
    |> Ash.Query.filter(run_id == ^run.id and passed != true)
    |> Ash.Query.sort(name: :asc)
    |> Ash.Query.limit(@most)
    |> Ash.Query.select([:name])
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> Enum.map(& &1.name)
  end

  defp could_not(suite, why), do: %{base(suite) | error: String.replace(why, @isolates, "")}

  defp base(suite) do
    %{
      suite: suite.shown_name,
      subject: suite.subject,
      passed: false,
      passing: 0,
      cases: 0,
      cost: nil,
      error: nil,
      failed: []
    }
  end

  @doc """
  An outcome as the terminal prints it, the cases that did not pass under it.

      iex> MishkaAutomation.Evals.Terminal.words(%{suite: "MCP hub", passed: false, passing: 1, cases: 2,
      ...>   cost: nil, error: nil, failed: ["Finds a page"], subject: "automation.hub"})
      "failed  MCP hub: 1 of 2 cases passed\\n          Finds a page"
  """
  @spec words(outcome()) :: String.t()
  def words(%{error: why, suite: name}) when is_binary(why), do: "failed  #{name}: #{why}"

  def words(outcome) do
    state = if(outcome.passed, do: "passed", else: "failed")
    cost = if(outcome.cost, do: ", $#{outcome.cost}", else: "")

    head =
      "#{state}  #{outcome.suite}: #{outcome.passing} of #{outcome.cases} cases passed#{cost}"

    Enum.join([head | Enum.map(outcome.failed, &("          " <> &1))], "\n")
  end
end
