# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Provide do
  @moduledoc """
  Makes the suites a site should have and does not yet (#329), when the Evals page is read: one for
  each installed subject (`MishkaAutomation.Evals.Subject`), and one for each workflow that holds a
  step a subject names in `step_types/0`, an AI step for the core's. So a part and a workflow have
  their row from the day they are there, and a subject an extension adds needs no line of its own
  anywhere. Archived workflows and template tries are left out; a workflow that is deleted takes
  its suite along.

  A suite with no example yet takes those its sources ship (`MishkaAutomation.Evals.Shipped`), so an
  extension's examples are counted before the first run. A workflow's suite takes those its template
  ships as it is made (`MishkaAutomation.Evals.FromTemplate`).

  For one site, or, for a master on All sites, for every site that has a project. Two reads when
  nothing is missing, three on All sites, and one insert for the suites that are.
  """

  require Ash.Query

  alias MishkaAutomation.{Evals, EvalSuite, Plugins, Project, Workflow}
  alias MishkaAutomation.Evals.{FromTemplate, Shipped}

  @doc """
  Makes what is missing on `site_id`, on every site that has a project for nil, and answers the ids
  of the suites it made, for a table that was read before.
  """
  @spec missing(String.t() | nil) :: [String.t()]
  def missing(site_id) do
    {of_workflows, of_parts} =
      Plugins.all(:eval_subjects)
      |> Enum.filter(&Plugins.values(&1).provided)
      |> Enum.split_with(&function_exported?(&1, :step_types, 0))

    parts(of_parts, site_id) ++ Enum.flat_map(of_workflows, &workflows(&1, site_id))
  end

  @doc "The step types that give a workflow a suite of its own, those of every installed subject."
  @spec step_types() :: [String.t()]
  def step_types do
    for subject <- Plugins.all(:eval_subjects),
        function_exported?(subject, :step_types, 0),
        type <- subject.step_types(),
        do: type
  end

  defp parts([], _site_id), do: []

  defp parts(subjects, site_id) do
    there =
      EvalSuite
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false, tenant: site_id)
      |> Ash.Query.filter(kind == :part)
      |> Ash.Query.load(:cases_count)
      |> Ash.read!(authorize?: false, page: false)

    names = MapSet.new(there, &{&1.site_id, &1.subject})

    new =
      for site <- sites(site_id),
          subject <- subjects,
          key = Plugins.key(subject),
          {site, key} not in names,
          {:ok, suite} = Evals.suite(key, site),
          do: suite

    empty = if(site_id, do: Enum.filter(there, &(&1.cases_count == 0)), else: [])
    Enum.each(new ++ empty, &Shipped.in_step/1)
    Enum.map(new, & &1.id)
  end

  defp sites(nil) do
    Project
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.distinct(:site_id)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.map(& &1.site_id)
  end

  defp sites(site_id), do: [site_id]

  defp workflows(subject, site_id) do
    keys = subject.step_types()

    Workflow
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> on_site(site_id)
    |> Ash.Query.filter(
      state != :archived and listed and
        fragment("? && ?::text[]", step_types, ^keys) and
        not exists(eval_suites, kind == :workflow)
    )
    |> Ash.Query.select([:id, :name, :site_id, :template_key, :draft])
    |> Ash.Query.unset([:load])
    |> Ash.read!(authorize?: false, page: false)
    |> Enum.group_by(& &1.site_id)
    |> Enum.flat_map(fn {site, workflows} -> made(subject, site, workflows) end)
  end

  defp on_site(query, nil), do: query
  defp on_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp made(subject, site_id, workflows) do
    values = Plugins.values(subject)
    %{proves: proves} = first = subject.suite()

    %Ash.BulkResult{status: :success, records: suites} =
      workflows
      |> Enum.map(
        &%{
          subject: values.key,
          part: values.part,
          name: String.slice(&1.name, 0, 80),
          proves: proves,
          stops: first[:stops] || :nothing,
          workflow_id: &1.id
        }
      )
      |> Ash.bulk_create(EvalSuite, :provide_workflow,
        tenant: site_id,
        authorize?: false,
        notify?: false,
        return_records?: true,
        return_errors?: true
      )

    of = Map.new(workflows, &{&1.id, &1})
    Enum.each(suites, &FromTemplate.bring(&1, of[&1.workflow_id]))
    Enum.map(suites, & &1.id)
  end
end
