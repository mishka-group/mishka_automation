# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Small do
  @moduledoc """
  How the suites of the parts that ask a model run (#335): each example brings a small workflow of its own,
  and it is tried safely (`MishkaAutomation.Evals.Trial`) as an example of a site's workflow is. So a part is
  tested through its real steps and its real gates, and an extension tests its own steps and tools the same
  way: it ships examples, no code of the bench.

  An example's `input` is

      %{
        "steps" => [%{"id" => "work", "type" => "ai.agent", "settings" => %{…}}],
        "start" => %{"page" => "…"},
        "given" => %{}
      }

  `"steps"` as a workflow's draft writes them (`"name"` and `"pipes"` when it has more than one),
  `"start"` what it is started with, `"given"` the answers of steps it does not run. The examples of a suite
  that is of one thing bring no steps: the subject writes them (`c:MishkaAutomation.Evals.Subject.of/2`).

  A run asks the model in use, or the one it was asked to try (`%{"model" => id}`, a `MishkaAutomation.Model`
  of the site), and acts as the suite's reader. Its version is the examples' steps and the models that answer
  them. Before it asks anything, the examples extensions and the core ship are proven
  (`MishkaAutomation.Evals.Baseline`): one that good work fails, or that doing nothing passes, ends the run as
  broken, and the suite says so. Then those of the suite are brought in step (`MishkaAutomation.Evals.Shipped`),
  since the workflows are made of what it holds.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.{Fingerprint, Tried, Worst}
  alias MishkaAutomation.AI.Models
  alias MishkaAutomation.{EvalCase, Evals, Project, Workflow}
  alias MishkaAutomation.Evals.{Baseline, Example, Shipped, Trial}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Html
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  # A try ends before the runner's own limit, so it is read and removed.
  @ends_before 20

  @doc """
  The callbacks of a subject whose examples bring their own small workflow, for a module that already uses
  `MishkaAutomation.Evals.Subject`: it writes only its values and `suite/0`.
  """
  defmacro __using__(_opts) do
    quote do
      alias MishkaAutomation.AI.Evals.Small

      @impl true
      defdelegate unready(site_ids), to: Small

      @impl true
      defdelegate remedy(suite), to: Small

      @impl true
      defdelegate prepare(suite, asked), to: Small

      @impl true
      defdelegate rehearsed(suite, asked), to: Small

      @impl true
      defdelegate worst(example, state), to: Small

      @impl true
      defdelegate first_alone?(example, state), to: Small

      @impl true
      defdelegate tools(suite), to: Small

      @impl true
      defdelegate asks(input), to: Small

      @impl true
      def input(input, _context), do: Small.input(input)

      @impl true
      def outcome(example, state),
        do: Small.outcome(example, state, __contract_values__().seconds)

      defoverridable input: 2, asks: 1
    end
  end

  @doc "The sites with no model, each with why, for a subject's `unready/1`."
  @spec unready([String.t()]) :: %{optional(String.t()) => String.t()}
  def unready(site_ids), do: site_ids |> Models.without() |> Map.new(&{&1, gettext("no model")})

  @doc "The page that connects a model, when the suite's site has none."
  @spec remedy(struct()) :: %{label: String.t(), path: String.t()} | nil
  def remedy(%{site_id: site_id}) do
    if Models.without([site_id]) != [],
      do: %{label: gettext("Connect a model"), path: Routes.settings_path("models")}
  end

  @doc "Makes ready what a run of `suite` needs: its examples proven, their steps read and a copy of each to try."
  @spec prepare(struct(), map()) ::
          {:ok, MishkaAutomation.Evals.Subject.prepared()} | {:error, String.t()}
  def prepare(suite, asked) do
    with {:ok, %{reader: reader, project: project}} <- standing(suite),
         {:ok, small, asking} <- read(suite, asked),
         {:ok, copies} <- copies(small, project, suite) do
      {:ok,
       %{
         state: %{
           site_id: suite.site_id,
           reader: reader,
           small: copies,
           unpriced: Worst.unpriced(asking)
         },
         version: version(suite, small, asking),
         reader_id: reader.id,
         model: asking |> Worst.models() |> Enum.join(", ") |> String.slice(0, 200),
         about: %{models: Worst.models(asking), model_ids: Worst.model_ids(asking)}
       }}
    end
  end

  # One of one thing runs what that says now: a prompt, a skill at its live version, the lessons in its reach.
  defp version(%{tests: tests} = suite, _small, asking) when is_binary(tests),
    do: {Fingerprint.of(asking, struct(Workflow, workflow(suite))), Worst.models(asking)}

  defp version(_suite, small, asking),
    do: {small |> Map.keys() |> Enum.sort(), Worst.models(asking)}

  defp workflow(suite), do: %{id: suite.workflow_id, site_id: suite.site_id}

  @doc """
  What a run of `suite` stands on: its shipped examples proven and in step, the person it acts as and the
  project its hidden workflows are in.
  """
  @spec standing(struct()) :: {:ok, %{reader: map(), project: Project.t()}} | {:error, String.t()}
  def standing(suite) do
    with nil <- suite |> shipped() |> Baseline.broken(%{site_id: suite.site_id}),
         :ok <- Shipped.in_step(suite),
         {:ok, reader} <- reader(suite),
         {:ok, project} <- project(suite.site_id) do
      {:ok, %{reader: reader, project: project}}
    else
      {:error, sentence} -> {:error, sentence}
      broken when is_binary(broken) -> {:error, broken}
    end
  end

  @doc "The examples every installed source ships for the subject of `suite`, as they are written."
  @spec shipped(struct()) :: [Example.t()]
  def shipped(suite) do
    for source <- Evals.parts(:eval_sources, suite.subject),
        function_exported?(source, :offer, 1),
        {:ok, shapes} <- [source.offer(suite)],
        shape <- shapes,
        {:ok, example} <- [Example.builder(shape)],
        do: example
  end

  @doc "What `worst/2` needs, with nothing made ready."
  @spec rehearsed(struct(), map()) :: {:ok, map()} | {:error, String.t()}
  def rehearsed(suite, asked) do
    with {:ok, small, asking} <- read(suite, asked),
         do:
           {:ok,
            %{
              site_id: suite.site_id,
              small: small,
              models: Worst.models(asking),
              unpriced: Worst.unpriced(asking)
            }}
  end

  defp reader(%{reader_id: id}) when is_binary(id) do
    MishkaCmsCore.Accounts.User
    |> Ash.get(id, authorize?: false, error?: false)
    |> case do
      {:ok, %{} = user} -> {:ok, AccessPermissions.with_permissions(user)}
      _gone -> {:error, said(gettext_noop("The person it acts as is not here any more."))}
    end
  end

  defp reader(_nobody),
    do: {:error, said(gettext_noop("It acts as nobody yet. Run it once by hand to act as you."))}

  # The copies need a project, as every workflow does: the site's first one.
  defp project(site_id) do
    Project
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.Query.limit(1)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{} = project} -> {:ok, project}
      _none -> {:error, said(gettext_noop("This site has no project yet."))}
    end
  end

  # The small workflow of each example, once, by its mark, with its steps that ask a model. The models are
  # read for all of them at once.
  defp read(suite, asked) do
    with {:ok, drafts} <- drafts(suite, asked),
         {:ok, definitions} <- definitions(drafts, suite.site_id),
         {:ok, steps} <- asking(definitions, suite.site_id) do
      {:ok,
       Map.new(drafts, fn {mark, draft} ->
         {mark,
          %{
            draft: draft,
            steps: Map.get(steps, mark, []),
            reads: Trial.reads(definitions[mark], suite.site_id)
          }}
       end), steps |> Map.values() |> List.flatten()}
    end
  end

  defp drafts(suite, asked) do
    case Evals.of(suite, asked) do
      nil ->
        {:ok, suite |> inputs() |> Map.new(&{mark(&1), draft(&1, asked["model"])})}

      {:ok, draft} ->
        {:ok, %{mark(%{}) => Tried.put(draft, asked, suite.site_id)}}

      {:error, sentence} ->
        {:error, sentence}
    end
  end

  defp inputs(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
    |> Ash.Query.select([:id, :input])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.map(& &1.input)
  end

  defp definitions(drafts, site_id) do
    Enum.reduce_while(drafts, {:ok, %{}}, fn {mark, draft}, {:ok, all} ->
      case Draft.definition(draft, site_id) do
        {:ok, definition} ->
          {:cont, {:ok, Map.put(all, mark, definition)}}

        {:error, [error | _more]} ->
          why = said(gettext_noop("The workflow is not ready to run. {$why}"), why: error.message)
          {:halt, {:error, why}}
      end
    end)
  end

  # Each step goes by its workflow and its own id while the steps of all are read together.
  defp asking(definitions, _site_id) when definitions == %{}, do: {:ok, %{}}

  defp asking(definitions, site_id) do
    all =
      for {mark, %{steps: steps}} <- definitions, step <- steps, do: %{step | id: {mark, step.id}}

    {_mark, any} = Enum.at(definitions, 0)

    with {:ok, steps} <- Worst.steps(%{any | steps: all}, site_id) do
      {:ok,
       Enum.group_by(steps, fn %{id: {mark, _id}} -> mark end, fn %{id: {_mark, id}} = step ->
         %{step | id: id}
       end)}
    end
  end

  defp copies(small, project, suite) do
    name = said(gettext_noop("Trials of {$name}"), name: suite.name) |> String.slice(0, 100)
    workflow = %Workflow{project_id: project.id, site_id: suite.site_id, step_retries: 0}

    Enum.reduce_while(small, {:ok, %{}}, fn {mark, one}, {:ok, all} ->
      case Trial.copy(workflow, one.draft, name) do
        {:ok, copy} ->
          {:cont, {:ok, Map.put(all, mark, Map.put(one, :copy, copy))}}

        {:error, _error} ->
          {:halt,
           {:error, said(gettext_noop("The workflow could not be made ready for its trials."))}}
      end
    end)
  end

  @doc "The jobs the examples of `suite` ask, for a subject's `jobs/1`. One read."
  @spec jobs(struct()) :: [String.t()]
  def jobs(suite) do
    for input <- inputs(suite),
        %{"settings" => %{"job" => job}} <- input["steps"] || [],
        uniq: true,
        do: job
  end

  @doc "The tools the steps of the examples of `suite` may call, for a subject's `tools/1`. One read."
  @spec tools(struct()) :: [String.t()]
  def tools(suite) do
    bringing =
      case Evals.of(suite) do
        nil -> inputs(suite)
        {:ok, draft} -> [draft]
        {:error, _gone} -> []
      end

    for input <- bringing,
        step <- input["steps"] || [],
        name <- Use.tools_of(step),
        uniq: true,
        do: name
  end

  @doc "What names the small workflow of an example's `input`."
  @spec mark(map()) :: String.t()
  def mark(input),
    do:
      Base.encode16(
        :crypto.hash(:sha256, :erlang.term_to_binary({input["steps"], input["pipes"]}))
      )

  @doc "The draft of the small workflow of `input`; each step with a model asks `model` when one is named."
  @spec draft(map(), String.t() | nil) :: map()
  def draft(input, model \\ nil) do
    %{
      "meta" => %{"name" => "Example"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => Enum.map(input["steps"] || [], &step(&1, model)),
      "pipes" => input["pipes"] || []
    }
  end

  defp step(step, model) do
    step
    |> Map.put("group", "main")
    |> Map.put_new("name", step["id"])
    |> Map.update("settings", %{}, &on_model(&1, model))
  end

  defp on_model(%{"job" => _job} = settings, model) when is_binary(model),
    do: settings |> Map.drop(["job", "fallback_id"]) |> Map.put("model_id", model)

  defp on_model(settings, _model), do: settings

  @doc "The most one try of `example` may cost."
  @spec worst(Example.t(), map()) :: Decimal.t()
  def worst(example, state) do
    case state.small[mark(example.input)] do
      %{steps: steps, reads: reads} ->
        marks = Trial.marks(reads, example.input)
        kept = Trial.answers(example.kept, marks)
        given = example.input["given"] || %{}

        data = %{
          "input" => example.input["start"],
          "steps" => kept |> Trial.pages() |> Map.merge(given)
        }

        Worst.of(steps, data, unread: Trial.unread(marks, kept), site_id: state.site_id)

      nil ->
        Decimal.new(0)
    end
  end

  @doc "Whether the first try of `example` reads something its other tries are then told."
  @spec first_alone?(Example.t(), map()) :: boolean()
  def first_alone?(example, state) do
    case state.small[mark(example.input)] do
      %{reads: reads} when reads != %{} ->
        marks = Trial.marks(reads, example.input)
        map_size(Trial.answers(example.kept, marks)) < map_size(marks)

      _nothing_read ->
        false
    end
  end

  @doc "Tries `example` once, within `seconds`."
  @spec outcome(Example.t(), map(), pos_integer()) ::
          {:ok, MishkaAutomation.Evals.Subject.outcome()}
          | {:no_result, String.t()}
          | {:no_result, String.t(), map()}
          | {:stop, String.t()}
  def outcome(example, state, seconds) do
    case state.small[mark(example.input)] do
      %{copy: copy, reads: reads} -> tried(copy, reads, example, state, seconds)
      nil -> {:no_result, said(gettext_noop("It was changed while the run went on."))}
    end
  end

  defp tried(copy, reads, example, state, seconds) do
    case Trial.run(copy, example.input,
           trial_of: copy.id,
           actor: state.reader,
           seconds: seconds - @ends_before,
           kept: example.kept,
           reads: reads
         ) do
      {:ok, %{asked: true} = tried} ->
        {:ok, Map.take(tried, [:data, :cost, :unpriced, :open, :kept])}

      {:ok, %{data: %{"failed" => failed}} = tried} ->
        {:no_result, Read.stopped(failed), tried}

      {:ok, _unasked} ->
        {:no_result, said(gettext_noop("No step asked a model, so there is nothing to grade."))}

      stopped ->
        stopped
    end
  end

  @doc "Checks the input of an example: steps, a start and the answers it gives."
  @spec input(map()) :: {:ok, map()} | {:error, String.t()}
  def input(%{"steps" => [_step | _more] = steps, "start" => start} = input) when is_map(start) do
    case Enum.all?(steps, &match?(%{"id" => _id, "type" => _type}, &1)) do
      true ->
        {:ok,
         input |> Map.take(["steps", "pipes", "start"]) |> Map.put("given", input["given"] || %{})}

      false ->
        {:error, gettext("Each step needs an id and a type.")}
    end
  end

  def input(_input), do: {:error, gettext("Say which steps run and what they are started with.")}

  @doc "What an example asks, in one line: what it is started with."
  @spec asks(map()) :: String.t()
  def asks(%{"start" => start}) when start != %{},
    do:
      start |> Map.values() |> Enum.map_join(", ", &(&1 |> Read.said() |> text())) |> Read.short()

  def asks(_input), do: gettext("Started with nothing")

  # The words of a page, one block after the other.
  defp text(said) do
    case Html.fragment(said) do
      {:ok, page} -> Enum.map_join(page, " ", &LazyHTML.text/1)
      {:error, sentence} -> sentence
    end
  end

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
