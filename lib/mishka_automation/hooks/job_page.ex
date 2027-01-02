# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.JobPage do
  @moduledoc """
  The tabs of a coding task's page (`automation.agents.job`, `MishkaAutomation.Events.job_page/0`, #70),
  on `"dashboard:page_parts"` (`MishkaCmsCoreWeb.Live.Admin.PageParts`) as an extension adds one of its
  own. Each is given the task as `record` and
  `%{actor:, site_id:, record:, may_write?:, round:, diff:, file:, job:, say_round:, taught:}`:

    * `overview` (10): its log, the work, the facts and the box its checks run in;
    * `changes` (20): the files its agent handed in, and the change of one;
    * `checks` (30): what the server's checks say of it, the evidence, the fix rounds and what the lesson writer made of them (`taught`);
    * `talk` (40): what its agent and people said, with the field to write to it;
    * `approvals` (50): what its agent asked a person for.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CodingTask, Plugins}
  alias MishkaAutomationWeb.Coding.{ChangesTab, ChecksTab, JobTabs}

  @page MishkaAutomation.Events.job_page()

  @impl true
  def call(%{page: @page, kind: :tab} = data), do: Plugins.append(data, :parts, tabs())
  def call(data), do: {:reply, data}

  @doc "A task's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs,
    do: [
      %{
        key: "overview",
        label: gettext_noop("Overview"),
        order: 10,
        render: {JobTabs, :overview}
      },
      %{key: "changes", label: gettext_noop("Changes"), order: 20, render: {ChangesTab, :tab}},
      %{key: "checks", label: gettext_noop("Checks"), order: 30, render: {ChecksTab, :tab}},
      %{
        key: "talk",
        label: gettext_noop("Conversation"),
        order: 40,
        render: {JobTabs, :talk},
        count: {__MODULE__, :talk_count}
      },
      %{
        key: "approvals",
        label: gettext_noop("Approvals"),
        order: 50,
        render: {JobTabs, :approvals},
        count: {__MODULE__, :asked_count}
      }
    ]

  @doc "How much was said on `task`: the lines of its log and what people wrote."
  @spec talk_count(CodingTask.t()) :: non_neg_integer() | nil
  def talk_count(%CodingTask{line_count: lines, said_count: said}), do: some(lines + said)

  @doc "How often its agent asked a person."
  @spec asked_count(CodingTask.t()) :: non_neg_integer() | nil
  def asked_count(%CodingTask{asked_count: asked}), do: some(asked)

  defp some(0), do: nil
  defp some(count), do: count
end
