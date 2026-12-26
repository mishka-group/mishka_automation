# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Builder do
  @moduledoc """
  The suite "Builder assistant" of a site (`automation.builder`, #335): a person says what they want, and the
  draft holds it, nothing else changed, and Undo gives the draft before back. A question or a wish nothing on
  the site can do changes nothing.

  Each try is a message to the real assistant (`MishkaAutomation.AI.Assistant.ask/4`), with its tools, its
  limits and the site's rules, on a hidden draft of the example's own (`MishkaAutomation.Evals.Trial.copy/3`)
  that nobody else has open (`MishkaAutomation.Builder.Page`). The page is closed and its talk cleared after
  the try; the draft and its run are swept a day later. It acts as the suite's reader and asks the model of the
  job `assistant`, so a run is not tried on another model: a person gives that job the other one.

  An example's `input` is

      %{"text" => "Run it on Fridays instead.", "draft" => %{"triggers" => […], "steps" => […], "pipes" => []}}

  with a new, empty draft when `"draft"` is left out. Its outcome's `data`:

    * `state`, how the answer ended (`done`, `asks`, `stopped`), and `text`, what the assistant wrote;
    * `changed`, how many changes landed, and `open`, how many things still hold a publish;
    * `start`, `on` and the settings of the draft's one start (`cron`, `event`, `timezone`);
    * `steps`, the types of its steps in their order, and `settings`, the settings of all of them as one text;
    * `undone`, whether Undo gave the first draft back; nothing when nothing changed.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.builder",
    label: "Builder assistant",
    summary: "Tells the assistant a wish and reads the draft it leaves.",
    part: :builder,
    work: "wishes",
    tries: 2,
    seconds: 240,
    at_once: 2

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Evals.Small
  alias MishkaAutomation.AI.Skill.BuildingWorkflow
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Builder.Page
  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Usage
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.WorkflowKind

  # A message ends after three minutes by itself; a try leaves room to read it.
  @waits 200

  @impl true
  def suite,
    do: %{
      runs_on: :hand,
      # A wish may cost all a message may, at each of its tries, and the others need room beside it.
      cap: Decimal.new(1),
      name: gettext("Builder assistant"),
      proves: gettext("A wish becomes the right change of a draft, and Undo takes it back.")
    }

  @impl true
  defdelegate unready(site_ids), to: Small

  @impl true
  defdelegate remedy(suite), to: Small

  @impl true
  def prepare(%{site_id: site_id} = suite, _asked) do
    with {:ok, %{reader: reader, project: project}} <- Small.standing(suite),
         {:ok, model} <- model(site_id) do
      {:ok,
       %{
         state: %{site_id: site_id, reader: reader, project_id: project.id, name: suite.name},
         version: {model, asked(site_id), BuildingWorkflow.module_info(:md5)},
         reader_id: reader.id,
         model: model
       }}
    end
  end

  defp model(site_id) do
    with {:error, _why, sentence} <- Assistant.standing(site_id), do: {:error, sentence}
  end

  # What the assistant is told and may do on the site.
  defp asked(site_id),
    do:
      Assistant.settings(%{
        subject: %{kind: WorkflowKind.key(), site_id: site_id},
        job: Assistant.job()
      })

  @impl true
  def rehearsed(suite, _asked), do: {:ok, %{site_id: suite.site_id}}

  @impl true
  def worst(_example, %{site_id: site_id}),
    do: site_id |> SiteLimits.assistant_cost() |> Decimal.from_float()

  @impl true
  def outcome(%{input: input}, %{reader: reader} = state) do
    of = %Workflow{project_id: state.project_id, site_id: state.site_id, step_retries: 0}
    name = said(gettext_noop("Trials of {$name}"), name: state.name) |> String.slice(0, 100)

    with {:ok, workflow} <- Trial.copy(of, draft(input), name),
         {:ok, page} <- Page.open(workflow, reader) do
      try do
        tried(page, input["text"], reader)
      after
        Assistant.clear(page, reader)
        Page.close(page)
      end
    else
      {:error, sentence} when is_binary(sentence) ->
        {:stop, sentence}

      {:error, _error} ->
        {:stop, said(gettext_noop("The workflow could not be made ready for its trials."))}
    end
  end

  defp tried(page, text, reader) do
    before = Page.draft(page)

    case Assistant.ask(page, text, reader) do
      {:ok, %{run_id: nil, note: note}} -> {:stop, note}
      {:ok, message} -> message |> ended() |> read(page, before)
      {:error, sentence} when is_binary(sentence) -> {:stop, sentence}
      {:error, :not_available} -> {:stop, Assistant.missing(reader.site_id)}
    end
  end

  defp ended(%{run_id: run_id, site_id: site_id} = message) do
    _run = Trial.follow(run_id, message.document_id, site_id, @waits)

    # What landed was written on the answer while it worked.
    case AssistantMessage.of_run(run_id, site_id) do
      %{state: :working} = working -> EndAnswer.settle(working)
      ended -> ended
    end
  end

  defp read(%{state: :working} = message, _page, _before),
    do:
      {:no_result,
       said(gettext_noop("It took longer than its {$seconds} seconds."), seconds: @waits),
       message |> spent() |> Map.put(:open, true)}

  # A budget, a request turned down or a provider in trouble: nothing about the assistant's work.
  defp read(%{state: :failed, note: note} = message, _page, _before),
    do: {:no_result, note, spent(message)}

  defp read(message, page, before) do
    draft = Page.draft(page)

    {:ok,
     Map.put(spent(message), :data, %{
       "state" => to_string(message.state),
       "text" => message.text,
       "changed" => length(message.changed),
       "open" => Enum.count(message.to_do, &EndAnswer.missing?/1),
       "start" => start(draft["triggers"]),
       "steps" => Enum.map(draft["steps"], & &1["type"]),
       "settings" => draft["steps"] |> Enum.map(& &1["settings"]) |> JSON.encode!(),
       "undone" => undone(message.step_ids, page, before)
     })}
  end

  defp spent(%{run_id: run_id, site_id: site_id}),
    do:
      Usage
      |> Ash.Query.filter(run_id == ^run_id)
      |> Ash.Query.select([:key, :cost, :cost_from])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Trial.spent()

  defp start([%{"type" => type} = start]),
    do:
      start
      |> Map.get("settings", %{})
      |> Map.take(~w(cron event timezone))
      |> Map.put("on", type)

  defp start(_none_or_many), do: %{}

  defp undone([], _page, _before), do: nil

  defp undone(steps, page, before),
    do: Enum.all?(steps, fn _step -> Page.undo(page) == :ok end) and Page.draft(page) == before

  defp draft(%{"draft" => %{} = draft}),
    do: draft |> Small.draft() |> Map.merge(Map.take(draft, ["triggers"]))

  defp draft(_new), do: Small.draft(%{})

  @impl true
  def input(%{"text" => text} = input, _context) when is_binary(text) do
    case String.trim(text) do
      "" -> {:error, gettext("Write what you want first.")}
      _wish -> {:ok, Map.take(input, ["text", "draft"])}
    end
  end

  def input(_input, _context), do: {:error, gettext("Write what you want first.")}

  @impl true
  def asks(%{"text" => text}), do: text

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
