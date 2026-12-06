# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.Generator do
  @moduledoc """
  Generators for Automation's resources (`Ash.Generator`), the way `MishkaCmsCore.Dev.Generator`
  makes the core's: a development seed and a test build their rows through the resource's own
  create action, so its changes and validations run (a project's first publisher, a connection's
  sealed secret, a trigger built from its type), never a row written around them. Hand one to
  `generate/1` or `generate_many/2`:

      generate(project(name: "Ops", actor: admin, tenant: site.id))

  `opts` are the action's input, overriding the defaults, with three call options taken out of
  them: `:actor`, `:tenant` (the site's id) and `:authorize?` (false when not given, as a seed has
  no actor).

  ## Every attribute an action accepts is named

  One a generator leaves out is invented by `Ash.Generator` from its type (an optional one is
  sometimes left out, sometimes random), which is looser than the resource, so every attribute an
  action accepts and every argument it takes has a default here, nil where the action has its own
  answer for none (a workflow's empty draft, its maker as owner). A row that belongs to another
  (`project_id`, `user_id`, `workflow_id`) defaults to nil and is always given: there is no
  sensible project, person or workflow to invent.
  """

  use Ash.Generator

  @call [:actor, :tenant, :authorize?]

  @doc "A project (`MishkaAutomation.Project`, `:create`); its actor becomes its first publisher."
  @spec project(keyword()) :: Ash.Generator.stream_data()
  def project(opts \\ []) do
    changeset_generator(
      MishkaAutomation.Project,
      :create,
      options(opts,
        name: sequence(:automation_project_name, &"Project #{&1}"),
        description: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A person's role in a project (`MishkaAutomation.ProjectMember`, `:add`): `project_id` and
  `user_id` are given, the role is `:viewer` unless named.
  """
  @spec project_member(keyword()) :: Ash.Generator.stream_data()
  def project_member(opts \\ []) do
    changeset_generator(
      MishkaAutomation.ProjectMember,
      :add,
      options(opts, project_id: nil, user_id: nil, role: :viewer)
    )
  end

  @doc """
  A workflow (`MishkaAutomation.Workflow`, `:create`) in the project `project_id`, a draft with a
  manual trigger and no steps unless a `draft` is given.
  """
  @spec workflow(keyword()) :: Ash.Generator.stream_data()
  def workflow(opts \\ []) do
    changeset_generator(
      MishkaAutomation.Workflow,
      :create,
      options(opts,
        name: sequence(:automation_workflow_name, &"Workflow #{&1}"),
        project_id: nil,
        draft: nil,
        start_with: nil,
        description: nil,
        level: nil,
        trigger_type: nil,
        how_often: nil,
        timezone: nil,
        cron: nil,
        event: nil,
        verify: nil,
        channel: nil,
        signal: nil,
        owner_id: nil,
        answered_by: nil,
        card_wait: nil,
        card_then: nil,
        new_project: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A connection (`MishkaAutomation.Connection`, `:create`): a webhook signing secret unless another
  `kind` is named, which needs no address, and a secret that never ends.
  """
  @spec connection(keyword()) :: Ash.Generator.stream_data()
  def connection(opts \\ []) do
    changeset_generator(
      MishkaAutomation.Connection,
      :create,
      options(opts,
        name: sequence(:automation_connection_name, &"Connection #{&1}"),
        description: nil,
        kind: "webhook_secret",
        options: %{},
        base_url: nil,
        secret: sequence(:automation_connection_secret, &"generated-secret-#{&1}"),
        ends_in: "never"
      )
    )
  end

  @doc """
  A trigger (`MishkaAutomation.Trigger`, `:add`) of the workflow `workflow_id`: a manual one,
  on, with repeats dropped, unless named.
  """
  @spec trigger(keyword()) :: Ash.Generator.stream_data()
  def trigger(opts \\ []) do
    changeset_generator(
      MishkaAutomation.Trigger,
      :add,
      options(opts, workflow_id: nil, type: "manual", settings: %{}, dedupe: true)
    )
  end

  @doc """
  A run (`MishkaAutomation.Run`, `:start`) of the workflow `workflow_id`, started by hand with no
  input, at its main start (or the start `start_key` names): its live version, or its draft when
  `draft: true` (sandbox only).
  """
  @spec run(keyword()) :: Ash.Generator.stream_data()
  def run(opts \\ []) do
    changeset_generator(
      MishkaAutomation.Run,
      :start,
      options(opts,
        workflow_id: nil,
        input: %{},
        sandbox: false,
        reason: nil,
        draft: false,
        start_key: nil
      )
    )
  end

  defp options(opts, defaults) do
    {call, overrides} = Keyword.split(opts, @call)
    Keyword.merge([defaults: defaults, overrides: overrides, authorize?: false], call)
  end
end
