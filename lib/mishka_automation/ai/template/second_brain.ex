# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.SecondBrain do
  @moduledoc """
  What the three "Second brain" templates (#317) share: `MishkaAutomation.AI.Template.SaveArticle`,
  `MishkaAutomation.AI.Template.MeetingNotes` and `MishkaAutomation.AI.Template.AskNotes`. Each
  starts by the form of Run now, and by a webhook once one is added on its Triggers tab, whose data
  has the names of that form. What each may spend is asked as in every template with an AI step
  (`MishkaAutomation.AI.Template.Parts`), and the two that keep a note ask how far it reaches
  (`reach_key/0`). It is also the check of their one need, a model key
  (`c:MishkaAutomation.Template.Need.connected?/1`).

  A run keeps no personal note (ADR 0037), so "only me" is no answer here: Capture on the
  Knowledge page keeps those. A note for the whole site waits for a person, as every note that
  reaches wider does (`MishkaAutomation.Knowledge.Share`).
  """

  defmodule Keeps do
    @moduledoc "What a template that keeps a note asks: who reads it, and what every AI template asks."
    use GuardedStruct, fragments: [MishkaAutomation.AI.Template.Parts.Asks]

    guardedstruct authorized_fields: true do
      field :reach, String.t(),
        default: "project",
        derives: "sanitize(trim) validate(enum=String[workflow::project::site])"
    end
  end

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Ask
  alias MishkaAutomationWeb.Routes

  @impl true
  def connected?(site_id), do: Ask.available?(site_id, "fast_cheap")

  @impl true
  def path, do: Routes.settings_path("models")

  @doc "The question \"Who can read what it saves?\", the scope of the note it keeps."
  @spec reach_key() :: keyword()
  def reach_key do
    [
      name: :reach,
      type: :select,
      options: [
        {gettext("Its project"), "project"},
        {gettext("This workflow alone"), "workflow"},
        {gettext("Everyone on this site, once a person agrees"), "site"}
      ],
      label: gettext("Who can read what it saves?"),
      required: true
    ]
  end

  @doc "The Keep a note step of `group`, from the values its AI step `facts` answered."
  @spec keep(String.t(), struct(), String.t(), String.t()) :: map()
  def keep(group, answers, text, link) do
    %{
      "id" => "keep",
      "group" => group,
      "type" => "knowledge.save",
      "name" => gettext("Keep the note"),
      "settings" => %{
        "title" => "{{steps.facts.output.title}}",
        "text" => text,
        "summary" => "{{steps.facts.output.summary}}",
        "tags" => ["{{steps.facts.output.tags}}"],
        "link" => link,
        "scope" => answers.reach
      }
    }
  end

  @doc "A step that says in the run's log why it ended early."
  @spec say(String.t(), String.t(), String.t(), String.t()) :: map()
  def say(id, group, name, message) do
    %{
      "id" => id,
      "group" => group,
      "type" => "flow.log",
      "name" => name,
      "settings" => %{"level" => "warn", "message" => message}
    }
  end

  @doc "A pipe that leaves `from` for `to` on the outcome `on`."
  @spec leaves(String.t(), String.t(), String.t(), String.t()) :: map()
  def leaves(from, to, on, label),
    do: %{"from" => from, "to" => to, "on" => on, "label" => label}

  @doc "A pipe from `from` to `to`, taken while the value at `path` is there."
  @spec holds(String.t(), String.t(), String.t(), String.t()) :: map()
  def holds(from, to, path, label) do
    %{
      "from" => from,
      "to" => to,
      "kind" => "condition",
      "label" => label,
      "condition" => %{"value" => path, "is" => "not_empty"}
    }
  end
end
