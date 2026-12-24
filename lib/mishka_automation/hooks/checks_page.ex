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

  A section is a `:panel` whose `area` places it: `"top"` across the page, `"proof"` the pair under
  it (the wider one first), `"learning"` the pair under that, and any other under them all. The
  page's own:

    * `automation.checks.loop` (10, top): the learning loop, this week
      (`MishkaAutomationWeb.Checks.Loop`);
    * `automation.checks.packs` (20, top): the packs of checks (`MishkaAutomationWeb.Checks.Packs`),
      which opens the head buttons `automation.checks.new_check` and `automation.checks.new_pack`;
    * `automation.checks.findings` (30, proof): what the checks found
      (`MishkaAutomationWeb.Checks.Findings`);
    * `automation.checks.lessons` (50, learning): the lessons made of what people refused
      (`MishkaAutomationWeb.Checks.Lessons`);
    * `automation.checks.versions` (60, learning): the versions of a step's prompt
      (`MishkaAutomationWeb.Checks.Versions`);
    * pale until it is built (`MishkaAutomationWeb.Checks.Later`): `automation.checks.judge`
      (40, proof).

  A section is a live component that reads by itself; what it is given and how it speaks with the
  page is in `MishkaAutomationWeb.Checks.Section`. A head button is a `:header_action` with
  `handle`, or one a section opens: with no `handle`, its press reaches every section as
  `{:head, key, params}`.

      def call(%{page: "automation.checks", kind: :panel, parts: parts} = data) do
        part = %{key: "my_extension.audits", label: "Audits", order: 25, area: "top", component: MyExtension.Audits}
        {:reply, %{data | parts: parts ++ [part]}}
      end
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Checks.{Findings, Later, Lessons, Loop, Packs, Versions}

  @page MishkaAutomation.Events.checks_page()

  @impl true
  def call(%{page: @page, kind: :panel} = data), do: Plugins.append(data, :parts, sections())
  def call(%{page: @page, kind: :header_action} = data), do: Plugins.append(data, :parts, head())
  def call(data), do: {:reply, data}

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
        area: "one_site",
        shown?: {Packs, :may_make?}
      },
      %{
        key: "automation.checks.new_pack",
        label: gettext_noop("New pack"),
        order: 20,
        icon: "plus",
        area: "one_site",
        shown?: {Packs, :may_make?}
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
        key: "automation.checks.packs",
        label: gettext_noop("Check packs"),
        order: 20,
        area: "top",
        component: Packs
      },
      %{
        key: "automation.checks.findings",
        label: gettext_noop("Findings"),
        order: 30,
        area: "proof",
        component: Findings
      },
      later(:judge, gettext_noop("The judge"), 40, "proof"),
      %{
        key: "automation.checks.lessons",
        label: gettext_noop("Lessons"),
        order: 50,
        area: "learning",
        component: Lessons
      },
      %{
        key: "automation.checks.versions",
        label: gettext_noop("Prompt versions"),
        order: 60,
        area: "learning",
        component: Versions
      }
    ]

  defp later(name, label, order, area),
    do: %{
      key: "automation.checks.#{name}",
      label: label,
      order: order,
      area: area,
      render: {Later, name}
    }
end
