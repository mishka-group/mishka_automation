# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Workflow do
  @moduledoc """
  What the suite of a workflow with an AI step tests (`workflow.steps`, a
  `MishkaAutomation.Evals.Subject`, #329): its steps, from its start to its end. Each workflow that
  holds an AI step has one (`step_types/0`), read by whoever sees the workflow and changed by
  whoever edits it.

  Its examples, run as a safe trial of the workflow, are #330's: until then nothing writes one, and
  `prepare/2` says so. `unready/1` names the sites with no model that answers, where nothing of a
  workflow's AI steps can be checked.
  """

  use MishkaAutomation.Evals.Subject,
    key: "workflow.steps",
    label: "Workflow steps",
    summary: "Runs a workflow with an example's start and reads what comes out.",
    part: :steps,
    work: "work",
    readers: ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Models
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Routes

  @impl true
  def suite,
    do: %{
      name: gettext("Workflow steps"),
      proves: gettext("Its AI steps still give a good answer, from its start to its end.")
    }

  @impl true
  def step_types do
    for module <- Plugins.all(:step_types),
        values = Plugins.values(module),
        values.kind in [:ai, :agent],
        do: values.key
  end

  @impl true
  def unready(site_ids), do: site_ids |> Models.without() |> Map.new(&{&1, gettext("no model")})

  @impl true
  def remedy(%{site_id: site_id}) do
    if Models.without([site_id]) != [],
      do: %{label: gettext("Connect a model"), path: Routes.settings_path("models")}
  end

  @impl true
  def prepare(_suite, _asked),
    do: {:error, plain("default", gettext_noop("Its examples cannot run yet."), [])}

  @impl true
  def outcome(_example, _state),
    do: {:stop, plain("default", gettext_noop("Its examples cannot run yet."), [])}
end
