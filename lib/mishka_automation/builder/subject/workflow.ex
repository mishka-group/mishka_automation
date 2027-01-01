# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Subject.Workflow do
  @moduledoc """
  A workflow as what the assistant works on (`MishkaAutomation.Builder.Subject`). It is one the person
  may edit when they may save its draft.
  """
  @behaviour MishkaAutomation.Builder.Subject

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}

  @to_do_most 20
  @waits "waits_each_time"

  @impl true
  def kinds, do: [WorkflowKind.key()]

  @impl true
  def open(kind, id, person) do
    with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: person),
         true <- workflow.state != :archived and may_edit?(workflow, person) do
      {:ok,
       %{
         kind: kind,
         id: workflow.id,
         site_id: workflow.site_id,
         name: workflow.name,
         project_id: workflow.project_id,
         record: workflow
       }}
    else
      _gone_or_refused -> refused()
    end
  end

  defp may_edit?(workflow, person),
    do:
      Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, person,
        tenant: workflow.site_id
      )

  @doc false
  @spec refused() :: {:error, String.t()}
  def refused, do: {:error, gettext("This workflow is not one you may change here.")}

  @impl true
  def building, do: ~w(workflows.step_types workflows.apply)

  @impl true
  def finding, do: []

  @impl true
  def anything?(%{document_id: id, site_id: site_id}) do
    case MishkaAutomation.get_workflow(id, tenant: site_id, authorize?: false) do
      {:ok, %{draft: %{"steps" => [_one | _more]}}} -> true
      _empty -> false
    end
  end

  # Read as who asked, a master too, whom no read of a site's people finds.
  @impl true
  def to_do(%{document_id: id, site_id: site_id, person_id: "" <> person_id}) do
    with {:ok, person} <- Actor.lookup(%{"id" => person_id}),
         ctx = %{actor: person, site_id: site_id, id: id, params: %{"id" => id}, token: nil},
         {:ok, %{document: document}} <- Document.load(ctx) do
      document
      |> Document.problems(ctx)
      |> Enum.filter(&(&1.rule == @waits or &1.level not in [:ok, :note]))
      |> Enum.sort_by(&(&1.rule != @waits))
      |> Enum.take(@to_do_most)
      |> Enum.map(&problem/1)
    else
      _gone_or_closed -> []
    end
  end

  def to_do(_asked_by_nobody_left), do: []

  # That a run nobody starts by hand waits for one at each step is told with the way to change it:
  # an answer that says what it does every Monday would leave it out.
  defp problem(%{rule: @waits, message: message, suggestion: suggestion} = problem),
    do: %{"level" => to_string(problem.level), "message" => "#{message}. #{suggestion}"}

  defp problem(problem) do
    %{
      "level" => to_string(problem.level),
      "message" => to_string(problem.message),
      "holds" => Publishing.holds?(problem) || nil,
      "try" => problem[:rule] == "sandbox" || nil,
      "step" => problem[:node],
      "group" => problem[:container],
      "pipe" => problem[:edge]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  @impl true
  def says(:looked),
    do: gettext_noop("It read the draft and looked for steps, and sent no change yet.")

  def says(:asks),
    do:
      gettext_noop(
        "Nothing was changed. What should the workflow do first, and when should it start?"
      )

  def says(:answered),
    do: gettext_noop("The draft is as it was. If you want something changed in it, say what.")

  def says(:mend),
    do:
      gettext_noop("What it changed is in the draft. Look at it, and say what is still missing.")

  def says(:ready),
    do:
      gettext_noop(
        "What it changed is in the draft, and nothing in it has to be fixed first: it is ready to look at and to try in the sandbox."
      )

  def says(:stopped),
    do:
      gettext_noop(
        "Nothing was changed. Ask for a part of it first, such as how it starts and its first step."
      )

  def says(:failed),
    do:
      gettext_noop(
        "Nothing was changed. Ask for a part of it, ask again later, or change the draft by hand."
      )
end
