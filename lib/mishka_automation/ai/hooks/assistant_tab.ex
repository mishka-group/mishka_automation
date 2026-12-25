# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.AssistantTab do
  @moduledoc """
  Brings the assistant (`MishkaAutomation.AI.Assistant`) to the workflow builder (#324) and to the page
  editor, for a page, a layout, an error page and a component (#327), on the builder's
  `builder:rails` registry: it draws the Assistant tab
  (`MishkaAutomationWeb.AI.AssistantTab`), and its key is what an ask is opened under.

  It is there on a site that has no model yet too, because the tab itself says what is missing and
  where it is set.
  """
  use MishkaInstaller.Event.Hook, event: "builder:rails", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.Builder.Subject
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomationWeb.AI.AssistantTab
  alias MishkaCmsCore.Builder.Descriptor
  alias MishkaCmsCore.Install.Extensions

  @app :mishka_automation

  @impl true
  def call(%{tabs: tabs} = payload), do: {:reply, %{payload | tabs: tabs ++ [assistant()]}}
  def call(payload), do: {:reply, payload}

  @doc "The assistant, as the builder collects it."
  @spec assistant() :: Descriptor.t()
  def assistant do
    {:ok, assistant} =
      Descriptor.builder(%{
        key: Assistant.key(),
        kind: :ai_backend,
        label: gettext_noop("Assistant"),
        editors: Subject.kinds(),
        render: AssistantTab,
        # Drawn with the builder's colour tokens, as the kind's own parts are.
        config: %{own: true, available?: {__MODULE__, :available?}}
      })

    assistant
  end

  @doc """
  Whether it is in the editor `editor` on the site `site_id`, asked by the builder each time a tab is
  drawn: always in the workflow builder, and in the page editor for a document of a site that has
  Automation on. Reads memory.
  """
  @spec available?(String.t() | nil, String.t()) :: boolean()
  def available?(site_id, editor),
    do: editor not in Subject.Section.kinds() or (is_binary(site_id) and on?(site_id))

  defp on?(site_id),
    do:
      Extensions.installed?(site_id, @app) and Extensions.active?(site_id, @app) and
        Switch.on?(site_id)
end
