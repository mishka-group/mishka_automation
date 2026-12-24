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
    * pale until each is built (`MishkaAutomationWeb.Checks.Later`), in the board's order:
      `automation.checks.packs` (20, proof), `automation.checks.findings` (30, proof),
      `automation.checks.judge` (40, proof), `automation.checks.lessons` (50, learning) and
      `automation.checks.versions` (60, learning).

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
  alias MishkaAutomationWeb.Checks.{Later, Loop}

  @page MishkaAutomation.Events.checks_page()

  @impl true
  def call(%{page: @page, kind: :panel} = data), do: Plugins.append(data, :parts, sections())
  def call(data), do: {:reply, data}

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
      later(:packs, gettext_noop("Check packs"), 20, "proof"),
      later(:findings, gettext_noop("Findings"), 30, "proof"),
      later(:judge, gettext_noop("The judge"), 40, "proof"),
      later(:lessons, gettext_noop("Lessons"), 50, "learning"),
      later(:versions, gettext_noop("Prompt versions"), 60, "learning")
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
