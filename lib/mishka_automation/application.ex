# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Application do
  @moduledoc """
  Mishka Automation's OTP application. It supervises the mishka_installer plugins the extension
  ships, each of which registers on its event when it starts, and the dynamic supervisor the
  engine's Jido instance runs under once it is first needed (`MishkaAutomation.Engine`).
  """

  use Application

  # The entry in the admin sidebar and every admin page's gate (`sidebar:menus`).
  @sidebar_menus [MishkaAutomationWeb.SidebarMenu]

  # Setting Automation up on a site: its permission names (`installer:extension:install`).
  @provision [MishkaAutomation.Provision]

  # The role accounts of a development site's seed (`installer:seed`).
  @seed [MishkaAutomation.Plugins.Seed]

  # The gate of every Automation setting (`settings:register`).
  @settings [MishkaAutomation.Plugins.AutomationSettings]

  # Track D: the site's defaults for decision cards (`settings:register`), and the Decisions
  # page's own tabs (`dashboard:page_parts`).
  @card_settings [MishkaAutomation.Plugins.CardSettings, MishkaAutomationWeb.Decisions.Parts]

  # Track H: the parts of Automation's Settings page (`dashboard:page_parts`).
  @settings_page [MishkaAutomationWeb.Settings.Parts]

  # Track B: the tabs of One run's step record (`dashboard:page_parts`).
  @run_page [MishkaAutomation.Plugins.RunPage]

  # Track G: One step type's own tabs and buttons (`dashboard:page_parts`).
  @step_type_page [MishkaAutomation.Plugins.StepTypePage]

  # Track E: the triggers' parts of One workflow and of Settings (`dashboard:page_parts`), and the
  # listeners of the CMS events a trigger may start on.
  @triggers [MishkaAutomationWeb.Triggers.Parts | MishkaAutomation.Triggers.Listeners.all()]

  # Track F: the Templates page's own buttons and One workflow's "Save as a template"
  # (`dashboard:page_parts`).
  @templates_page [MishkaAutomation.Plugins.TemplatesPage, MishkaAutomation.Plugins.SaveTemplate]

  @builder [
    MishkaAutomation.Plugins.BuilderKind,
    MishkaAutomation.Plugins.BuilderGroupKeys,
    MishkaAutomation.Plugins.BuilderSheetTabs,
    MishkaAutomation.Plugins.PipeMenu,
    MishkaAutomation.Plugins.BuilderAuditInsights
  ]

  # Track C: One workflow's own tabs and "More actions" entries (`dashboard:page_parts`).
  @workflow_page [MishkaAutomation.Plugins.WorkflowPage]

  # Follow-ups (pages): the Runs page's own head buttons (`dashboard:page_parts`).
  @runs_page [MishkaAutomation.Plugins.RunsPage]

  # Track pf: the Projects page's own button and drawer card (`dashboard:page_parts`).
  @projects_page [MishkaAutomation.Plugins.ProjectsPage]

  @doc """
  Every mishka_installer plugin this extension ships, all of which `start/2` supervises. A plugin
  left out of it never registers, so the event it listens on never reaches it. The builder's (the
  workflow builder, a kind of mishka_cms_builder on `builder:kinds`, the keys of the groups it adds
  on `builder:node:before_add_container`, its History sheet's Drafts and Versions tabs on
  `builder:sheet:tabs`, its pipe menu on `builder:context:actions`, and its Audit's card on
  `builder:audit:insights`) are left out when mishka_cms_builder is not installed.
  """
  @spec plugins() :: [module()]
  def plugins,
    do:
      @provision ++
        @seed ++
        @settings ++
        @card_settings ++
        @settings_page ++
        @run_page ++
        @triggers ++
        @sidebar_menus ++
        @step_type_page ++
        @workflow_page ++
        @runs_page ++
        @templates_page ++
        @projects_page ++
        builder(builder?())

  @doc "Whether mishka_cms_builder is installed, so the workflow builder can open."
  @spec builder?() :: boolean()
  def builder?, do: Code.ensure_loaded?(MishkaCmsBuilderWeb.Live.BuilderLive)

  defp builder(true), do: @builder
  defp builder(false), do: []

  @impl true
  def start(_type, _args) do
    children = [
      {DynamicSupervisor, name: MishkaAutomation.Engine.Instances, strategy: :one_for_one}
      | plugins()
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: MishkaAutomation.Supervisor)
  end
end
