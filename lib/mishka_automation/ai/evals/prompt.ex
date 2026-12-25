# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Prompt do
  @moduledoc """
  "A prompt" of New suite (`automation.prompt`, #43): one AI step of a workflow with fixed input. Its cases ask
  that step alone, as the live version writes it now, so a change of the prompt is tried on them with no other
  step run. What the step reads of the steps before it, or of how the workflow was started, each case says
  itself: `steps.fetch.output.text` is asked as `fetch_text` in the case's form (`fixed/1`).

  A suite is of the workflow's id and the step's, `workflow:step` (`MishkaAutomation.Learning.Prompts`), and of
  that workflow, so who may not read the workflow reads nothing of it. The workflow's own suite
  (`MishkaAutomation.AI.Evals.Workflow`) runs it from its start to its end, and is what may stop its publish.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.prompt",
    label: "A prompt",
    summary: "One AI step with fixed input.",
    part: :steps,
    provided: false,
    tries_models: true,
    work: "work",
    tries: 3,
    seconds: 240,
    at_once: 3,
    case_form: MishkaAutomation.Evals.Page.WorkflowCaseForm,
    readers: ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.Workflow, as: Whole
  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.Learning.Prompts
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Definition

  @impl true
  def suite,
    do: %{
      name: gettext("A prompt"),
      proves: gettext("One AI step still gives a good answer to the same input.")
    }

  @impl true
  def of(%{tests: tests, workflow_id: id, site_id: site_id}, asked)
      when is_binary(tests) and is_binary(id) do
    step_id = String.replace_prefix(tests, id <> ":", "")

    with {:ok, workflow} <- workflow(id, site_id),
         {draft, _tested} = Trial.tested(workflow, asked),
         %{} = step <- Enum.find(draft["steps"] || [], &(&1["id"] == step_id)) do
      {:ok, alone(fixed(step), draft)}
    else
      nil -> {:error, said(gettext_noop("Its step is not in the workflow any more."))}
      {:error, sentence} -> {:error, sentence}
    end
  end

  def of(_suite, _asked), do: {:error, said(gettext_noop("It is of no step."))}

  defp workflow(id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.load(:live_version)
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{state: :archived}} -> {:error, said(gettext_noop("Its workflow is archived."))}
      {:ok, %{} = workflow} -> {:ok, workflow}
      _gone -> {:error, said(gettext_noop("Its workflow is not here any more."))}
    end
  end

  defp alone(step, draft) do
    draft
    |> Map.take(["knowledge"])
    |> Map.merge(%{
      "meta" => %{"name" => "Example"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [step |> Map.take(~w(id name type settings)) |> Map.put("group", "main")],
      "pipes" => []
    })
  end

  @doc """
  `step` with each value it reads from anywhere but the start asked as input instead, under a name made of
  its path. Pure.

      iex> step = %{"type" => "ai.generate", "settings" => %{"prompt" => "Sum up {{steps.fetch.output.text}} for {{input.who}}"}}
      iex> MishkaAutomation.AI.Evals.Prompt.fixed(step)["settings"]["prompt"]
      "Sum up {{input.fetch_text}} for {{input.who}}"
  """
  @spec fixed(map()) :: map()
  def fixed(step) do
    paths = for {path, _place} <- Definition.uses(step), do: path
    {given, others} = Enum.split_with(paths, &String.starts_with?(&1, "input."))
    taken = for "input." <> rest <- given, do: rest |> String.split(".") |> hd()
    names = Map.new(others, &{&1, "input." <> free(name(&1), taken)})
    Map.update(step, "settings", %{}, &renamed(&1, names))
  end

  defp name(path),
    do:
      path
      |> String.split(".", trim: true)
      |> Enum.reject(&(&1 in ["steps", "output"]))
      |> Enum.join("_")

  defp free(name, taken), do: if(name in taken, do: free(name <> "_", taken), else: name)

  defp renamed(value, names) when is_map(value),
    do: Map.new(value, fn {key, inner} -> {key, renamed(inner, names)} end)

  defp renamed(value, names) when is_list(value), do: Enum.map(value, &renamed(&1, names))
  defp renamed(value, names) when is_map_key(names, value), do: names[value]

  defp renamed(value, names) when is_binary(value) do
    Enum.map_join(Helpers.parts(value), fn
      {:path, path, _written} when is_map_key(names, path) -> "{{" <> names[path] <> "}}"
      {:path, _path, written} -> written
      {:text, text} -> text
    end)
  end

  defp renamed(value, _names), do: value

  @impl true
  def things(site_id, actor) do
    for prompt <- Prompts.prompts(%{actor | site_id: site_id}),
        do: %{
          value: prompt.id,
          label: prompt.step <> " · " <> prompt.workflow,
          workflow_id: prompt.workflow_id
        }
  end

  @impl true
  defdelegate input(input, context), to: Whole

  @impl true
  defdelegate asks(input), to: Whole

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence), do: plain("default", sentence, [])
end
