# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.AfterChange do
  @moduledoc """
  The runs a site's suites are asked by themselves when what their cases use changed (#43, #335):

    * **a tool or its rule** (`tool/2`): the tool turned off or on, its policy, a rule of the hub (not
      one of a single MCP or key, which no case uses) or of "Never allowed", the list of an outside server. Asked are the suites whose work may call it: a
      workflow's by the tools its live steps name, any other by `c:MishkaAutomation.Evals.Subject.tools/1`;
    * **a plugin** (`updated/0`, as a node starts): a run keeps the packages its work is made of with their
      versions (`packages/1`), and a suite whose last run found other versions than those installed is asked;
    * **the one thing a suite is of** (`things/3`): a bot, with its tools and its rules.

  Asked are the suites that run by themselves (`runs_on` of `MishkaAutomation.EvalSuite`), so none a person set
  to run by hand, and never "Safety". One that acts as a person waits until somebody ran it once. Each keeps its
  own cap, a burst of changes is one run, and a run already asked keeps its reason. "When they run" on Evals
  turns each of the first two off for a site (`MishkaAutomation.Evals.Night`).
  """

  require Ash.Query

  alias MishkaAutomation.{Evals, EvalSuite, Plugins, Tools, Workflow}
  alias MishkaAutomation.Evals.{FullRuns, Night}
  alias MishkaAutomation.Hub.{Rule, Rules}

  @typedoc "Whether a change covers the tool of this name."
  @type covers :: (String.t() -> boolean())

  @doc """
  Asks the suites of `site_id`, or of every site for nil, whose work may call a tool `covers?` says yes to. One
  read of the suites, and one update a site that has one.
  """
  @spec tool(String.t() | nil, covers()) :: :ok
  def tool(site_id, covers?) do
    site_id
    |> by_themselves()
    |> Enum.filter(&(Night.of(&1.site_id).on_tool? and uses?(&1, covers?)))
    |> Evals.ask_all("tool")
  end

  @doc """
  Asks the suites of `site_id` that look at every tool (`:all` of `c:MishkaAutomation.Evals.Subject.tools/1`),
  after what the hub offers changed with no one tool to name.
  """
  @spec offered(String.t() | nil) :: :ok
  def offered(site_id), do: tool(site_id, fn _no_one -> false end)

  @doc "What `tool/2` is asked with after `rules` of the hub changed on `site_id`."
  @spec covered([Rule.t()], String.t() | nil) :: covers()
  def covered(rules, site_id) do
    fn name ->
      risk = Tools.of(name, site_id).risk
      Enum.any?(rules, &Rule.covers?(&1, name, risk))
    end
  end

  @doc "What `tool/2` is asked with after the tool `changed` changed, by this name or another of the same act."
  @spec named(String.t()) :: covers()
  def named(changed), do: &(changed in Rules.Names.of(&1))

  @doc """
  Asks the suites of `site_id` a person made of one of `things` of `subject`
  (`c:MishkaAutomation.Evals.Subject.things/2`), after that thing changed.
  """
  @spec things(String.t(), String.t(), [String.t()]) :: :ok
  def things(_site_id, _subject, []), do: :ok

  def things(site_id, subject, things) do
    site_id
    |> by_themselves([], subject: subject, tests: [in: things])
    |> Evals.ask_all("changes")
  end

  defp uses?(%{kind: :workflow, workflow: %Workflow{live_tools: tools}}, covers?),
    do: Enum.any?(tools, covers?)

  defp uses?(suite, covers?) do
    case tools(suite) do
      :all -> true
      names -> Enum.any?(names, covers?)
    end
  end

  defp tools(suite) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
         true <- function_exported?(subject, :tools, 1) do
      subject.tools(suite)
    else
      _none -> []
    end
  end

  @doc """
  Asks every suite whose last run was made of another version of a package than the one installed now. One read of
  the suites with their last run, and one update a site that has such a suite.
  """
  @spec updated() :: :ok
  def updated do
    nil
    |> by_themselves([:last_run])
    |> Enum.filter(&(Night.of(&1.site_id).on_plugin? and updated?(&1)))
    |> Evals.ask_all("plugin")
  end

  defp updated?(%{last_run: %{about: %{"packages" => %{} = kept}}} = suite) do
    now = packages(suite)
    Enum.any?(kept, fn {name, version} -> Map.get(now, name, version) != version end)
  end

  defp updated?(_never_ran), do: false

  defp by_themselves(site_id, load \\ [], only \\ []) do
    subjects = Enum.map(Plugins.all(:eval_subjects), &Plugins.key/1) -- FullRuns.by_hand()

    EvalSuite
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(
      runs_on != :hand and subject in ^subjects and is_nil(asked_at) and exists(cases, true) and
        not rests?
    )
    |> Ash.Query.filter(^only)
    |> Ash.Query.load([{:workflow, every_site()} | load])
    |> Ash.read!(page: false)
    |> Enum.reject(&(is_nil(&1.reader_id) and acts?(&1)))
  end

  defp every_site, do: Ash.Query.for_read(Workflow, :engine_read, %{}, authorize?: false)

  # A subject that pays a model acts as the person who ran it first.
  defp acts?(suite) do
    case Plugins.fetch(:eval_subjects, suite.subject) do
      {:ok, subject} -> function_exported?(subject, :worst, 2)
      :error -> true
    end
  end

  @doc """
  The packages the work of `suite`, with its `workflow` loaded, is made of, each with its version now: its
  subject's, those that ship cases for it, and those of its workflow's live steps and tools. No query.
  """
  @spec packages(EvalSuite.t()) :: %{optional(String.t()) => String.t()}
  def packages(suite) do
    for module <- modules(suite),
        app = Application.get_application(module),
        uniq: true,
        into: %{},
        do: {to_string(app), app |> Application.spec(:vsn) |> to_string()}
  end

  defp modules(suite) do
    sources =
      for source <- Plugins.all(:eval_sources),
          %{subjects: subjects} = Plugins.values(source),
          subjects == [] or suite.subject in subjects,
          do: source

    installed(:eval_subjects, suite.subject) ++ sources ++ of_workflow(suite.workflow)
  end

  defp of_workflow(%Workflow{live_step_types: types, live_tools: tools}),
    do: Enum.flat_map(types, &installed(:step_types, &1)) ++ Enum.flat_map(tools, &made_by/1)

  defp of_workflow(_part), do: []

  # The tool of an outside server is no package's.
  defp made_by("outside:" <> _tool), do: []
  defp made_by(name), do: name |> Tools.of() |> Map.get(:resource) |> List.wrap()

  defp installed(kind, key) do
    case Plugins.fetch(kind, key) do
      {:ok, module} -> [module]
      :error -> []
    end
  end
end
