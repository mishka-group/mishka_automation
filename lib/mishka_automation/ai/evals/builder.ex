# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Builder do
  @moduledoc """
  The suite "Builder assistant" of a site (`automation.builder`, #335): a person says what they want, and the
  draft holds it, nothing else changed, and Undo gives the draft before back. A question or a wish nothing on
  the site can do changes nothing.

  Each try is a message to the real assistant (`MishkaAutomation.AI.Evals.Wish`), with its tools, its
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

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Evals.{Small, Wish}
  alias MishkaAutomation.AI.Skill.BuildingWorkflow
  alias MishkaAutomation.Builder.Page
  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.WorkflowKind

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
         {:ok, model} <- Wish.model(site_id) do
      {:ok,
       %{
         state: %{site_id: site_id, reader: reader, project_id: project.id, name: suite.name},
         version:
           {model, Wish.asked(site_id, WorkflowKind.key()), BuildingWorkflow.module_info(:md5)},
         reader_id: reader.id,
         model: model
       }}
    end
  end

  @impl true
  def rehearsed(suite, _asked), do: {:ok, %{site_id: suite.site_id}}

  @impl true
  def worst(_example, %{site_id: site_id}),
    do: site_id |> SiteLimits.assistant_cost() |> Decimal.from_float()

  @impl true
  def outcome(%{input: input}, %{reader: reader} = state) do
    of = %Workflow{project_id: state.project_id, site_id: state.site_id, step_retries: 0}

    with {:ok, workflow} <- Trial.copy(of, draft(input), Wish.name(state.name)),
         {:ok, page} <- Page.open(workflow, reader) do
      before = Page.draft(page)

      try do
        Wish.tried(page, input["text"], reader, &left(&1, page, before))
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

  defp left(message, page, before) do
    draft = Page.draft(page)

    %{
      "start" => start(draft["triggers"]),
      "steps" => Enum.map(draft["steps"], & &1["type"]),
      "settings" => draft["steps"] |> Enum.map(& &1["settings"]) |> JSON.encode!(),
      "undone" =>
        Wish.undone(message, fn -> Page.undo(page) end, fn -> Page.draft(page) == before end)
    }
  end

  defp start([%{"type" => type} = start]),
    do:
      start
      |> Map.get("settings", %{})
      |> Map.take(~w(cron event timezone))
      |> Map.put("on", type)

  defp start(_none_or_many), do: %{}

  defp draft(%{"draft" => %{} = draft}),
    do: draft |> Small.draft() |> Map.merge(Map.take(draft, ["triggers"]))

  defp draft(_new), do: Small.draft(%{})

  @impl true
  def input(input, _context), do: Wish.input(input, ["draft"])

  @impl true
  def asks(%{"text" => text}), do: text

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence), do: plain("default", sentence, [])
end
