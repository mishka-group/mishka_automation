# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.ModelKey do
  @moduledoc """
  The need of every step that asks a model (`c:MishkaAutomation.StepType.need/0`): the site has a model
  for the job `fast_cheap` or `default`, which an admin sets under Settings, Models. The Builder's
  to-do list says which job of a workflow has none.
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Ask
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
  def path, do: Routes.settings_path("models")
end
