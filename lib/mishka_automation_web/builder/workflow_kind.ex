# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WorkflowKind do
  @moduledoc """
  The workflow builder (#33) as an editor kind of mishka_cms_builder (`MishkaCmsCore.Builder.Kind`):
  the builder draws the page, the canvas, undo, autosave and who holds the draft, and Automation
  brings the document (`MishkaAutomationWeb.Builder.Document`) and its parts.

  It opens at Automation's own address, `/admin/dashboard/automation/workflows/:id/edit`
  (`MishkaAutomationWeb.Routes`), for whom holds the workflow area; it is added on `builder:kinds`
  by `MishkaAutomation.Hooks.BuilderKind`. One person edits a draft at a time (`editing
  :single`): the first to open it holds it, the rest watch, and ten idle minutes free it.

  Another extension adds a rail tab, a ⌘K command, a toolbar button or a check to this editor
  through the builder's registries (`MishkaCmsCore.Builder.Events`), naming this kind's key,
  `"automation.workflow"`, in the descriptor's `editors`.

  It calls its parts steps, groups and pipes (the History says "Added a step"), and draws the run
  log line at the foot of the canvas (`MishkaAutomationWeb.Builder.RunLog.foot/1`).

  Its parts draw with the builder's colour tokens only (`chrome` `dark :tokens`), so they follow
  dark mode with no filter island around them, and the edge colours are tokens too. A narrow
  toolbar keeps + Group, + Condition and the latest run, and hands + Loop, then Tidy up, to its
  ••• menu first (`priority`); the builder's own History, Code and Audit fold before any of them.

  Its top bar: a press on the title renames the workflow, the Level is a chip on the status line
  tinted by the level (`MishkaAutomationWeb.Builder.Live.level_tone/1`), the title has the
  project's chip (and the site's for a master), and Publish takes one of three looks
  (`MishkaAutomationWeb.Builder.Live.stage_state/1`): something to publish, blocked by a finding,
  or the live version. The publish window says what a publish does and which runs are in flight;
  the rail has no Publish tab of its own. Its ••• menu offers "Save as a template" to whoever may
  save one (`MishkaAutomationWeb.Template.SaveWindow.Builder`), the same form as One workflow's.

  Its pipes are drawn as the design draws them: 3 px lines with no arrowhead, the two ports they
  join ringed in the pipe's colour, and a badge tinted by its tone; a pipe leaves a group's side on
  the line of its header, so it stays put when a step is added, and leaves its foot or enters its
  head in the middle; corners are nearly square (2 px), as the design's lines meet. The graph flows
  down (`direction :down`): Tidy up lays it out in rows, a branch's targets side by side under it
  and a join centred under its branches, and a pipe to a group below leaves its group's foot and
  enters the other's head.

  Its Audit is the builder's own gervaz table and template, mounted with Automation's
  `MishkaAutomationWeb.UIAdapter.Audit` (`audit ui_adapter`): it falls back to the builder's Audit
  adapter, so a piece it overrides takes Automation's look and the rest keep the builder's.
  """
  use MishkaCmsCore.Builder.Kind

  editor do
    key("automation.workflow")
    label "Workflow builder"
    canvas(:graph)
    editing(:single)
    views([:canvas, :outline, :code])
    code(language: "json", write: true)
    permissions(["admin:dashboard:automation:workflow"])
    document(MishkaAutomationWeb.Builder.Document)
    selection_params(node: "step", container: "group", edge: "pipe")
  end

  graph do
    zoom(min: 10, max: 150, step: 10)
    container_width(262)
    node_component({MishkaAutomationWeb.Builder.Nodes, :step})
    container_component({MishkaAutomationWeb.Builder.Nodes, :group})
    edge_label_component({MishkaAutomationWeb.Builder.Nodes, :pipe_label})

    edge_colours(
      plain: [
        line: "var(--pb-text-muted-3)",
        fill: "var(--pb-fill)",
        border: "var(--pb-border)",
        ink: "var(--pb-text-3)"
      ],
      ok: [
        line: "var(--pb-success-solid)",
        fill: "var(--pb-success-soft-5)",
        border: "var(--pb-success-line-3)",
        ink: "var(--pb-success)"
      ],
      no: [
        line: "var(--pb-danger-solid-2)",
        fill: "var(--pb-danger-soft)",
        border: "var(--pb-danger-line)",
        ink: "var(--pb-danger)"
      ],
      loop: [
        line: "var(--pb-warning-solid-3)",
        fill: "var(--pb-warning-soft)",
        border: "var(--pb-warning-line)",
        ink: "var(--pb-warning)"
      ]
    )

    ports(sides: [:left, :right, :top, :bottom], anchor: :header)
    direction(:down)
    edge(corner: 2, stub: 16, air: 12, lane: 8, width: 3, ends: :dots)

    words(
      node: "step",
      nodes: "steps",
      container: "group",
      containers: "groups",
      edge: "pipe",
      edges: "pipes"
    )
  end

  chrome do
    left_width(320)
    window(width: 620, radius: 20)
    assistant_note("It will build or change a workflow from a sentence, and explain a run.")

    narrow_notice(
      "The builder needs a wide screen. On a phone you can read a workflow, run it, pause it and answer its cards."
    )

    footer({MishkaAutomationWeb.Builder.RunLog, :foot})
    dark(:tokens)
  end

  palette do
    tree(true)
    tab(:steps, label: "Steps", entries: {MishkaAutomationWeb.Builder.Library, :steps})

    tab(:tools,
      label: "Tools",
      entries: {MishkaAutomationWeb.Builder.Library, :added},
      shown: {MishkaAutomationWeb.Builder.Library, :tools?}
    )

    tab(:skills,
      label: "Skills",
      entries: {MishkaAutomationWeb.Builder.Library, :added},
      shown: {MishkaAutomationWeb.Builder.Library, :skills?}
    )
  end

  rail do
    tab(:workflow,
      label: "Workflow",
      icon: "sliders",
      render: MishkaAutomationWeb.Builder.WorkflowRail
    )

    tab(:step,
      label: "Step",
      icon: "box",
      selection: :node,
      render: MishkaAutomationWeb.Builder.StepRail
    )

    tab(:group,
      label: "Group",
      icon: "frames",
      selection: :container,
      render: MishkaAutomationWeb.Builder.GroupRail
    )

    tab(:pipe,
      label: "Pipe",
      icon: "arrow_right",
      selection: :edge,
      render: MishkaAutomationWeb.Builder.PipeRail
    )
  end

  toolbar do
    action :add_group, label: "+ Group", icon: "frames", priority: 1, run: {:op, :add_container}

    action :add_pipe,
      label: "+ Condition",
      icon: "arrow_right",
      priority: 1,
      run: {:window, MishkaAutomationWeb.Builder.FormWindow.AddPipe}

    action :add_loop,
      label: "+ Loop",
      icon: "refresh",
      priority: 2,
      run: {:window, MishkaAutomationWeb.Builder.FormWindow.AddLoop}

    action :tidy, label: "Tidy up", icon: "grid", priority: 3, run: :tidy

    action :latest_run,
      label: {MishkaAutomationWeb.Builder.Live, :toggle_label},
      icon: "clock",
      priority: 1,
      run: :toggle_overlay
  end

  topbar do
    action :level,
      label: {MishkaAutomationWeb.Builder.Live, :level_label},
      place: :status,
      tone: {MishkaAutomationWeb.Builder.Live, :level_tone},
      run: {:drawer, MishkaAutomationWeb.Builder.RunLog.Level}

    action :rename,
      label: "Rename",
      place: :title,
      run: {:window, MishkaAutomationWeb.Builder.FormWindow.RenameWorkflow}

    action :save_template,
      label: "Save as a template",
      icon: "copy",
      place: :more,
      shown: {MishkaAutomationWeb.Template.SaveWindow.Builder, :may_save_template?},
      run: {:window, MishkaAutomationWeb.Template.SaveWindow.Builder}
  end

  stage do
    publish({:window, MishkaAutomationWeb.Builder.FormWindow.Publish})
    read({MishkaAutomation.Builder.Publishing, :read})
    label({MishkaAutomationWeb.Builder.Live, :stage_label})
    pill({MishkaAutomation.Builder.Publishing, :pill})
    may({MishkaAutomation.Builder.Publishing, :may_publish?})
    locked({MishkaAutomation.Builder.Publishing, :locked})
    state({MishkaAutomationWeb.Builder.Live, :stage_state})
  end

  preview do
    form({:window, MishkaAutomationWeb.Builder.Preview.Window})
    label "Try in the sandbox"
  end

  audit do
    ui_adapter(MishkaAutomationWeb.UIAdapter.Audit)
  end

  @doc "The kind's key: the section of its sessions and the action of its route."
  @spec key() :: String.t()
  def key, do: "automation.workflow"
end
