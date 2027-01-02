# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ChecksPage do
  @moduledoc """
  The sections of Checks and learning (`automation.checks`, `MishkaAutomation.Events.checks_page/0`,
  #41), registered on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) like any
  other extension's, so an extension adds a section or a head button to the page the same way, and
  hides or reorders the page's own on `"checks:sections"`
  (`MishkaAutomation.Events.checks_sections/0`).

  A section is a `:panel` whose `area` names where it stands: `"top"` above the tabs, whichever is
  shown, or a tab (`tabs/0`: `"checks"`, `"findings"`, `"lessons"`, `"prompts"`), which it joins by its
  `order`. With no `area`, or any other word, it gets a tab of its own, named by its `label`, whose
  word in the address is the part's `key`. The page's own:

    * `automation.checks.loop` (10, top): the learning loop, this week
      (`MishkaAutomationWeb.Checks.Loop`);
    * `automation.checks.needs` (15, top): what waits for the person who looks
      (`MishkaAutomationWeb.Checks.Needs`);
    * `automation.checks.care` (17, checks): the checks that need a look (`MishkaAutomationWeb.Checks.Care`);
    * `automation.checks.packs` (20, checks): the packs of checks (`MishkaAutomationWeb.Checks.Packs`),
      which opens the head buttons `automation.checks.new_check` and `automation.checks.new_pack`;
    * `automation.checks.judge` (30, checks): who writes, who judges, and how far the judge may be
      trusted (`MishkaAutomationWeb.Checks.JudgeCard`);
    * `automation.checks.findings` (40, findings): what the checks found
      (`MishkaAutomationWeb.Checks.Findings`);
    * `automation.checks.lessons` (50, lessons): the lessons made of what people refused
      (`MishkaAutomationWeb.Checks.Lessons`);
    * `automation.checks.versions` (60, prompts): the versions of a step's prompt
      (`MishkaAutomationWeb.Checks.Versions`).

  A section is a live component that reads by itself, while its tab is shown; what it is given and how
  it speaks with the page is in `MishkaAutomationWeb.Checks.Section`. A tab of a plugin has the scope of
  the page's own: one site, or every site for a master on All sites (`all_sites` of what it is given), where
  it shows every site's records, each with its site. A head button is a
  `:header_action` with `handle`, or one a section opens: with no `handle` its press reaches the
  sections that are drawn as `{:head, key, params}`, after the page opened the tab its `area` names.

      def call(%{page: "automation.checks", kind: :panel, parts: parts} = data) do
        part = %{key: "my_extension.audits", label: "Audits", order: 45, area: "findings", component: MyExtension.Audits}
        {:reply, %{data | parts: parts ++ [part]}}
      end
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  alias MishkaAutomationWeb.Checks.{
    Care,
    Findings,
    JudgeCard,
    Lessons,
    Loop,
    Needs,
    Packs,
    Spend,
    Versions
  }

  @page MishkaAutomation.Events.checks_page()

  @impl true
  def call(%{page: @page, kind: :panel} = data), do: Plugins.append(data, :parts, sections())
  def call(%{page: @page, kind: :header_action} = data), do: Plugins.append(data, :parts, head())
  def call(data), do: {:reply, data}

  @doc "The tabs of the page, in their order; a section with another `area` brings its own."
  @spec tabs() :: [%{key: String.t(), label: String.t()}]
  def tabs,
    do: [
      %{key: "checks", label: gettext_noop("Checks")},
      %{key: "findings", label: gettext_noop("Findings")},
      %{key: "lessons", label: gettext_noop("Lessons")},
      %{key: "prompts", label: gettext_noop("Prompts")}
    ]

  @doc "The page's own head buttons, which `MishkaAutomationWeb.Checks.Packs` opens."
  @spec head() :: [map()]
  def head,
    do: [
      %{
        key: "automation.checks.new_check",
        label: gettext_noop("New check"),
        order: 10,
        icon: "plus",
        tone: :secondary,
        shown?: {Packs, :may_make?},
        handle: {Packs, :new_check}
      },
      %{
        key: "automation.checks.new_pack",
        label: gettext_noop("New pack"),
        order: 20,
        icon: "plus",
        shown?: {Packs, :may_make?},
        handle: {Packs, :new_pack}
      }
    ]

  @doc "The page's own sections, in the shape `PageParts.Part` takes."
  @spec sections() :: [map()]
  def sections,
    do: [
      %{
        key: "automation.checks.loop",
        label: gettext_noop("The learning loop, this week"),
        order: 10,
        area: "top",
        component: Loop
      },
      %{
        key: "automation.checks.needs",
        label: gettext_noop("Needs you now"),
        order: 15,
        area: "top",
        component: Needs
      },
      %{
        key: "automation.checks.care",
        label: gettext_noop("Checks that need a look"),
        order: 17,
        area: "checks",
        component: Care
      },
      %{
        key: "automation.checks.packs",
        label: gettext_noop("Check packs"),
        order: 20,
        area: "checks",
        component: Packs
      },
      %{
        key: "automation.checks.spend",
        label: gettext_noop("What the checks cost and caught"),
        order: 25,
        area: "checks",
        component: Spend
      },
      %{
        key: "automation.checks.judge",
        label: gettext_noop("Rules for a judge"),
        order: 30,
        area: "checks",
        component: JudgeCard
      },
      %{
        key: "automation.checks.findings",
        label: gettext_noop("Findings"),
        order: 40,
        area: "findings",
        component: Findings
      },
      %{
        key: "automation.checks.lessons",
        label: gettext_noop("Lessons"),
        order: 50,
        area: "lessons",
        component: Lessons
      },
      %{
        key: "automation.checks.versions",
        label: gettext_noop("Prompt versions"),
        order: 60,
        area: "prompts",
        component: Versions
      }
    ]
end
