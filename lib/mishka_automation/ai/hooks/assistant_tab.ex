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
  alias MishkaAutomationWeb.AI.Assistant.Open
  alias MishkaAutomationWeb.AI.AssistantTab
  alias MishkaCmsBuilder.DocumentSession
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
        config: %{own: true, available?: {__MODULE__, :available?}, take: {__MODULE__, :take}}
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

  @doc """
  Asks the assistant for `person` what the editor hands on: a finding of its Audit nobody has a fix for
  (`MishkaCmsBuilder.Assistant`, "A wish the editor hands on"). It is a message of the talk like one they
  wrote, with the same rules, and the tab shows the work. A builder that hands nothing on never calls it.

  The model is told which finding it is and every part it holds for: the wish's `rule` and `targets`
  (`{:node | :container | :edge, id}`), or its `node_id` alone from a builder that names no more.
  """
  @spec take(Open.session(), map(), map()) :: :ok | {:error, String.t()}
  def take(session, %{text: text} = wish, person) do
    document = Open.document(session)

    case Assistant.ask(document, text, person, about: Open.found(session, wish)) do
      {:ok, _answer} -> :ok
      {:error, :not_available} -> {:error, Assistant.missing(site(session)) || again()}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp site(%DocumentSession{} = session), do: DocumentSession.record_site(session)
  defp site(%{site_id: site_id}), do: site_id

  defp again, do: gettext("The assistant was not ready. Press it again.")

  defp on?(site_id),
    do:
      Extensions.installed?(site_id, @app) and Extensions.active?(site_id, @app) and
        Switch.on?(site_id)
end
