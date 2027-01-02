# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.Trial do
  @moduledoc """
  "Test it on a draft" of a skill's page (#65): one piece of work answered twice at the same moment,
  with one version of the skill and with another one or none, so a person reads what the skill
  changes before it is live.

  The work is a text somebody pasted with what a step would ask of it, or an AI step that ran: its
  instructions and its prompt as that run filled them, asked again as one text answer, whatever
  shape the step itself gives.

  Each answer is a private question (`MishkaAutomation.ask/1`): it starts no run and keeps nothing
  of the text or the answer, and nothing outside is changed. It is a real call, so its cost counts
  in the site's budget and the person's. A test of a skill that is off sends it all the same.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Ask, Plugins, StepRun}
  alias MishkaAutomation.Engine.{Data, Steps}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Skills
  alias MishkaAutomation.Skills.Page
  alias MishkaAutomation.Spend.AnsweredBy
  alias MishkaGervaz.Messages

  @lately 20
  @timeout 120_000
  @most_tokens 2_048

  @typedoc """
  What to test: `site_id`, the `version` to try and the one `beside` it (a number, or nil for no
  skill), the `model_id` (nil for the site's default one), and the work, `text` with what is `asked`
  of it, or `step_run_id`, a step that ran.
  """
  @type work :: %{
          site_id: String.t(),
          version: pos_integer(),
          beside: pos_integer() | nil,
          model_id: String.t() | nil,
          asked: String.t() | nil,
          text: String.t() | nil,
          step_run_id: String.t() | nil
        }

  @typedoc "One of the two answers: which version answered, and what it said or why it did not."
  @type side :: %{
          version: pos_integer() | nil,
          text: String.t() | nil,
          error: String.t() | nil,
          model: String.t() | nil,
          cost: number() | nil,
          unpriced: non_neg_integer(),
          tokens: non_neg_integer(),
          files: [String.t()],
          wrote: %{by: map(), cost: Decimal.t() | nil, at: DateTime.t()} | nil
        }

  @doc "Whether `site_id` has a model a test can ask. Two queries."
  @spec available?(String.t() | nil) :: boolean()
  def available?(nil), do: false
  def available?(site_id), do: Ask.available?(site_id)

  @doc """
  What the test's form offers on `site_id`: its `models` as `{label, id}`, and the `steps`, the
  latest AI steps that ran, as the person may read them, as `{label, id}`. Four queries.
  """
  @spec offers(String.t(), map()) :: %{
          models: [{String.t(), String.t()}],
          steps: [{String.t(), String.t()}]
        }
  def offers(site_id, actor) do
    %{
      models: site_id |> Providers.connected() |> Providers.job_models(),
      steps: site_id |> steps(actor) |> Enum.map(&{step_label(&1), &1.id})
    }
  end

  # A person who may not read the site's runs is offered none of their steps.
  defp steps(site_id, actor) do
    StepRun
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(type in ^asking_types() and state == :succeeded and recorded == false)
    |> Ash.Query.select([:id, :step_id, :inserted_at])
    |> Ash.Query.load([:step_name, :workflow_name, :run_number])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@lately)
    |> Ash.read()
    |> case do
      {:ok, steps} -> steps
      {:error, _not_a_reader_of_runs} -> []
    end
  end

  defp asking_types do
    for module <- Plugins.all(:step_types),
        %{kind: :ai, key: key} <- [Plugins.values(module)],
        do: key
  end

  defp step_label(step),
    do:
      gettext("{$step} · {$workflow} · run {$n :number}",
        step: step.step_name || step.step_id,
        workflow: step.workflow_name || "",
        n: step.run_number
      )

  @doc """
  The two answers of `work` for `skill` (`MishkaAutomation.Skills.Page.read/2`), asked side by side
  as `actor`, with the text that was tried: `{:ok, %{text:, sides: [with, beside]}}`, or
  `{:error, sentence}` when there is nothing to ask. Waits for both.
  """
  @spec run(Page.t(), work(), map()) ::
          {:ok, %{text: String.t(), sides: [side()]}} | {:error, String.t()}
  def run(skill, work, actor) do
    with {:ok, question} <- question(work, actor) do
      asks = Enum.map([work.version, work.beside], &ask_of(skill, &1, question, work, actor))

      sides =
        Steps
        |> Task.Supervisor.async_stream_nolink(asks, & &1.(),
          timeout: @timeout + 10_000,
          on_timeout: :kill_task
        )
        |> Enum.zip_with([work.version, work.beside], fn
          {:ok, side}, _version ->
            side

          {:exit, _reason}, version ->
            silent(version, gettext("The model gave no answer in time."))
        end)

      {:ok, %{text: question.shown, sides: sides, site_id: work.site_id}}
    end
  end

  defp ask_of(skill, version, question, work, actor),
    do: Messages.in_caller_locale(fn -> side(skill, version, question, work, actor) end)

  # The words go in as values, so a "{{" in them stays text.
  defp question(%{step_run_id: id} = work, actor) when is_binary(id) do
    with {:ok, %{} = step} <- past(id, work.site_id, actor),
         {:ok, %{"prompt" => prompt} = sent} when is_binary(prompt) <- sent(step) do
      {:ok,
       %{
         prompt: "{{input.asked}}",
         values: %{asked: prompt},
         instructions: sent["system"],
         max_tokens: min(sent["max_tokens"] || @most_tokens, @most_tokens),
         shown: prompt
       }}
    else
      _gone_or_not_readable ->
        {:error, gettext("This step can not be tried again: its run is gone.")}
    end
  end

  defp question(%{text: text, asked: asked}, _actor) do
    {:ok,
     %{
       prompt: "{{input.asked}}\n\n<<<text\n{{input.text}}\ntext>>>",
       values: %{asked: asked, text: text},
       instructions: nil,
       max_tokens: @most_tokens,
       shown: text
     }}
  end

  defp past(id, site_id, actor) do
    StepRun
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :step_id, :type])
    |> Ash.Query.load(branch: [:data, :item, :index], run: [version: [:definition]])
    |> Ash.read_one()
  end

  # What the step's own preview says it sent, from the settings and the data of its run.
  defp sent(%{run: run, step_id: step_id, type: type} = step_run) do
    definition = run.definition || run.version.definition

    with {:ok, module} <- Plugins.fetch(:step_types, type),
         %{} = step <- Enum.find(definition["steps"], &(&1["id"] == step_id)),
         {:ok, settings} <- module.info().settings.builder(step["settings"] || %{}) do
      {:ok, module.preview(settings, %{data: data(run, step_run.branch)})}
    end
  end

  # The data the step read there, as the engine hands it, its item's too in a group for each item.
  defp data(run, branch) do
    branch = branch || %{data: %{}, item: nil, index: nil}
    steps = Map.merge(run.data["steps"] || %{}, branch.data["steps"] || %{})

    %{
      "steps" => Data.resolve(steps, tenant: run.site_id, authorize?: false),
      "input" => run.input,
      "run" => Data.run(run),
      "item" => branch.item && branch.item["value"],
      "index" => branch.index
    }
  end

  defp side(skill, version, question, work, actor) do
    %{
      site_id: work.site_id,
      actor: actor,
      private: true,
      name: gettext("A test of the skill {$title}", title: skill.title),
      prompt: question.prompt,
      values: question.values,
      instructions: question.instructions,
      max_tokens: question.max_tokens,
      timeout_ms: @timeout,
      model_id: work.model_id,
      skills: skill |> sent_version(version, actor) |> List.wrap()
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> MishkaAutomation.ask()
    |> answered(version)
  end

  defp sent_version(_skill, nil, _actor), do: nil

  defp sent_version(skill, version, actor) do
    files = Page.files(skill, version, actor)
    {:ok, folder} = Skills.folder(%{title: skill.title, files: Enum.map(files, &file/1)})

    %{
      slug: skill.slug,
      title: skill.title,
      description: folder.summary,
      instructions: folder.instructions,
      skill_id: skill.row && skill.row.id,
      version: version,
      off?: false,
      files: folder.files
    }
  end

  defp file(file), do: Map.take(file, [:path, :text, :kind])

  defp answered({:ok, answer}, version) do
    %{
      silent(version, nil)
      | text: answer.answer,
        model: answer.model,
        cost: answer.usage["cost"],
        unpriced: answer.usage["unpriced_calls"] || 0,
        tokens: answer.usage["tokens_in"] + answer.usage["tokens_out"],
        files: answer.files_read,
        wrote: AnsweredBy.asked(answer)
    }
  end

  defp answered({:error, :not_available}, version),
    do: silent(version, gettext("This site has no model for it. Set one in Settings first."))

  defp answered({:error, :timeout}, version),
    do: silent(version, gettext("The model gave no answer in time."))

  defp answered({:error, sentence}, version) when is_binary(sentence),
    do: silent(version, sentence)

  defp answered({:error, _errors}, version),
    do: silent(version, gettext("This text is too long to test. Try a shorter one."))

  defp silent(version, error),
    do: %{
      version: version,
      text: nil,
      error: error,
      model: nil,
      cost: nil,
      unpriced: 0,
      tokens: 0,
      files: [],
      wrote: nil
    }
end
