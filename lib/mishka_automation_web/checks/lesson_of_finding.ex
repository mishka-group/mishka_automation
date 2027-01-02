# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.LessonOfFinding do
  @moduledoc """
  What a finding led to, in its drawer on Checks and learning (#423): its lesson, a press away on the tab Lessons, and for
  a person who may keep notes "Write a lesson from it" (`MishkaAutomation.Finding`, `:write_lesson`), whose words are
  asked in a question (`ask/0`) and wait for a person as any lesson.

  ## Test ids

  `checks-finding-lesson`, `checks-finding-to-lesson`, `checks-finding-write-lesson`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Checks.Taught
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @writers ["admin:dashboard:automation:knowledge:write"]

  @doc "Whether `actor` may write a lesson."
  @spec writes?(map()) :: boolean()
  def writes?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @writers)

  @doc "Asks for the words of a lesson."
  @spec ask() :: keyword()
  def ask,
    do: [
      title: gettext("Write a lesson from this finding"),
      body:
        gettext(
          "Say in a sentence what the next run should do. Once a person approved it, every run of this step reads it."
        ),
      confirm_label: gettext("Keep the lesson"),
      reason: [
        label: gettext("The lesson"),
        placeholder:
          gettext("Link to a page's full address. Short ones break in the newsletter."),
        required: true
      ]
    ]

  attr(:finding, :map, required: true)
  attr(:context, :map, required: true)

  @doc "The lesson the finding led to, nothing for none."
  def section(assigns) do
    ~H"""
    <Components.drawer_section
      :if={@finding.lesson}
      title={gettext("The lesson it led to")}
      testid="checks-finding-lesson"
    >
      <Components.drawer_list items={[
        %{
          title: @finding.lesson.title,
          note: stands(@finding.lesson.tab),
          patch: Taught.way(@finding.lesson, @context),
          testid: "checks-finding-to-lesson"
        }
      ]} />
    </Components.drawer_section>
    """
  end

  attr(:finding, :map, required: true)
  attr(:actor, :map, required: true)
  attr(:target, :any, required: true)

  @doc "The press that writes one, for who may and a finding that led to none."
  def write(assigns) do
    ~H"""
    <Components.action_button
      :if={is_nil(@finding.lesson_id) and writes?(@actor)}
      phx-click="lesson"
      phx-target={@target}
      data-testid="checks-finding-write-lesson"
    >
      {gettext("Write a lesson from it")}
    </Components.action_button>
    """
  end

  defp stands(:proposed), do: gettext("It waits for a person.")
  defp stands(:active), do: gettext("Runs read it.")
  defp stands(:retired), do: gettext("It is retired: no run reads it any more.")
  defp stands(nil), do: gettext("A person dismissed it.")
end
