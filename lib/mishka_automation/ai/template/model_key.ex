# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.ModelKey do
  @moduledoc """
  The need of every step that asks a model (`c:MishkaAutomation.StepType.need/0`): the site has a
  model, with a key, for each job the template's own steps ask, or the model a step names, which an
  admin sets under Settings, Models. It asks what the to-do list of the workflow made from it asks
  (`MishkaAutomation.AI.Unanswered`), so the two never differ: a comparison that one of its
  candidates can answer misses nothing. A template that lists the need with no step to ask for has it
  with a model for `fast_cheap` or `default`.
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{Ask, Unanswered}
  alias MishkaAutomationWeb.Routes

  @doc "The need, as an entry holds it."
  @spec need() :: map()
  def need,
    do: %{
      kind: :setup,
      check: __MODULE__,
      name: gettext("A model key"),
      help: gettext("An admin sets one under Settings, Models.")
    }

  @impl true
  def connected?(site_id), do: Ask.available?(site_id, "fast_cheap")

  @impl true
  def connected?(site_id, steps),
    do: steps |> Unanswered.steps(site_id) |> Enum.all?(&(not &1.stops?))

  @impl true
  def path, do: Routes.settings_path("models")
end
