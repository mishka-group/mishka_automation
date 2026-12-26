# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Workflow.Unreadable do
  @moduledoc """
  A live version that no longer builds starts nothing: it was published before its rules changed, a
  CMS event it starts on hands other fields now, or a step's type is not installed any more. A publish
  refuses all of these, so only a version that is live already comes here.

  The first event or call that meets it is kept as a failed signal, marks the workflow
  (`unreadable_since`, `unreadable_why`) and tells its owner once. While the mark stands every other
  one is only counted (`MishkaAutomation.Triggers.TurnedAway`), and the workflow's page says why nothing
  starts. That page does not wait for an event: it builds the live version itself (`seen/1`). Each event still tries: a start that goes well, once the extension is back, takes the mark
  away, and so does a publish.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Helpers.OwnerNotice
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Definition
  alias MishkaAutomationWeb.Routes

  @tag :unreadable

  @doc "The error of a start whose version does not build, as `MishkaAutomation.Resources.Changes.StartRun` adds it."
  @spec error(String.t()) :: keyword()
  def error(message), do: [{:field, :workflow_id}, {:message, message}, {@tag, true}]

  @doc "Whether a start was refused since its version does not build."
  @spec error?(term()) :: boolean()
  def error?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &error?/1)
  def error?(%{vars: vars}), do: vars[@tag] == true
  def error?(_other), do: false

  @doc "Marks `workflow` with `why`: true for the one call that did, on any server."
  @spec mark(Workflow.t(), String.t()) :: boolean()
  def mark(%{unreadable_since: %DateTime{}}, _why), do: false
  def mark(workflow, why), do: written?(workflow, :cannot_read, %{why: String.slice(why, 0, 500)})

  @doc "A start of `workflow` built: the mark is gone. Nothing is asked when there is none."
  @spec clear(Workflow.t()) :: :ok
  def clear(%{unreadable_since: nil}), do: :ok

  def clear(workflow) do
    written?(workflow, :reads_again, %{})
    :ok
  end

  # Each action's own filter lets one write through.
  defp written?(workflow, action, arguments) do
    workflow
    |> Ash.Changeset.for_update(action, arguments, tenant: workflow.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _workflow} -> true
      {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> false
      {:error, error} -> raise error
    end
  end

  @doc "Tells the owner of `workflow` that nothing starts, and `why`."
  @spec tell(Workflow.t(), String.t()) :: :ok
  def tell(workflow, why) do
    body =
      plain("default", gettext_noop("\"{$workflow}\" is live but starts nothing. {$why}"),
        workflow: workflow.name,
        why: why
      )

    OwnerNotice.send(workflow, %{
      type: "automation:starts:unreadable",
      title: gettext_noop("A workflow starts nothing"),
      body: body,
      severity: :error,
      icon: "hero-exclamation-triangle",
      link: Routes.workflow_path(workflow.id),
      open: gettext("Open the workflow"),
      metadata: %{"workflow_id" => workflow.id},
      purpose: "automation_starts_unreadable",
      about: {Workflow, workflow.id},
      key: "#{workflow.id}/unreadable/#{workflow.live_version_id}"
    })

    :ok
  end

  @doc """
  The live `workflow` as its next start finds it, for its page: marked in memory when the live version
  no longer builds, although nothing tried to start it yet. It takes the workflow with its
  `live_version` and its definition loaded, asks nothing and writes nothing.
  """
  @spec seen(Workflow.t()) :: Workflow.t()
  def seen(%{state: :active, live_version: %{definition: %{} = stored}} = workflow) do
    case Definition.builder(stored) do
      {:ok, _definition} ->
        workflow

      {:error, errors} ->
        since = workflow.unreadable_since || DateTime.utc_now()
        %{workflow | unreadable_since: since, unreadable_why: why(errors, stored)}
    end
  end

  def seen(workflow), do: workflow

  @doc """
  Why the version `stored` does not build, from its `errors`: the first one in the words the Audit
  says it in, led by the name of its step, and what to do.
  """
  @spec why([map()], map()) :: String.t()
  def why(errors, stored), do: no_step_type(errors, stored) || first(errors, stored)

  @doc "The sentence of a step whose type no installed extension runs; nil when every error is of another rule."
  @spec no_step_type([map()], map()) :: String.t() | nil
  def no_step_type(errors, stored) do
    with %{step: id} when is_binary(id) <-
           errors |> List.wrap() |> Enum.find(&(&1[:rule] == "step_type")),
         %{} = step <- step(stored, id) do
      plain(
        "default",
        gettext_noop(
          "Step {$step} uses the step type {$type}, which no installed extension runs. Install it again, or remove the step in the builder."
        ),
        step: step["name"] || step["id"],
        type: step["type"]
      )
    else
      _another_rule -> nil
    end
  end

  @doc "Why the draft `stored` starts nothing, from its `errors`: the first one, led by the name of its step, and what to do."
  @spec draft([map()], map()) :: String.t()
  def draft(errors, stored) do
    case no_step_type(errors, stored) || led_first(errors, stored) do
      nil -> gettext("This draft has problems. Correct them in the builder first.")
      {:led, problem} -> corrected_first(problem)
      sentence -> sentence
    end
  end

  defp corrected_first(problem),
    do:
      plain("default", gettext_noop("{$problem}. Correct it in the builder first."),
        problem: problem
      )

  defp first(errors, stored) do
    case led_first(errors, stored) do
      {:led, problem} ->
        plain(
          "default",
          gettext_noop(
            "Its live version can no longer be read. {$problem}. Correct it in the builder and publish it again."
          ),
          problem: problem
        )

      nil ->
        gettext(
          "Its live version can no longer be read. Open it in the builder and publish it again."
        )
    end
  end

  defp led_first(errors, stored) do
    case errors |> List.wrap() |> DraftChange.listed() do
      [%{"message" => <<_, _::binary>> = problem} = error | _more] ->
        {:led, stored |> step(error["step"]) |> led(String.trim_trailing(problem, "."))}

      _unsaid ->
        nil
    end
  end

  defp led(%{"name" => <<_, _::binary>> = name}, problem), do: "#{name}: #{problem}"
  defp led(_no_name, problem), do: problem

  defp step(stored, id) do
    steps = stored |> Shapes.to_data() |> Map.get("steps") || []
    Enum.find(steps, &(is_map(&1) and is_binary(id) and &1["id"] == id))
  end

  @doc "What a page says of a live workflow that is marked: its title and why, or nil."
  @spec said(Workflow.t()) :: %{title: String.t(), text: String.t()} | nil
  def said(%{state: :active, unreadable_since: %DateTime{}, unreadable_why: why}),
    do: %{title: gettext("It is live, but nothing starts"), text: why}

  def said(_workflow), do: nil
end
