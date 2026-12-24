# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.CheckReceipts do
  @moduledoc """
  "Look at a change the CMS could not verify" (#84): when a tool an agent used answered, but the
  CMS did not find what it said it changed (`MishkaAutomation.Receipts.Finished`), a person is asked
  to look. An approval ends the run; turned down, the run ends as rejected, so what was not right
  stays in the run history.

  It asks who looks, which operation (any, or one such as `blog:blog_post:publish`) and whose tools
  (an agent's, or everyone's). It needs "Keep agent receipts" on, and no model.
  """

  defmodule Asks do
    @moduledoc "Its questions: who looks, which operation, whose tools, and the card."
    use GuardedStruct,
      fragments: [MishkaAutomation.Template.Asks.Approver, MishkaAutomation.Template.Asks.Card]

    guardedstruct authorized_fields: true do
      field :operation, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=120, regex=^[a-z0-9_]+(:[a-z0-9_]+)+$])"

      field :by, String.t(),
        default: "agent",
        derives: "sanitize(trim) validate(enum=String[agent::anyone])"
    end
  end

  use MishkaAutomation.Template,
    key: "check_receipts",
    label: "Look at a change the CMS could not verify",
    summary:
      "When a tool answered well but the CMS did not find what it changed, it asks a person to look.",
    settings: Asks,
    group: "Monitoring",
    source: "Core",
    icon: "shield",
    tint: :lavender,
    usual_cost: "no model cost",
    needs: [
      %{
        kind: :setup,
        check: MishkaAutomation.Template.KeepReceipts,
        name: "Keep agent receipts",
        help: "A master turns it on in the CMS settings"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Alert.OnReceipts
  alias MishkaAutomation.Receipts.Finished
  alias MishkaAutomation.Template.Questions

  @impl true
  def sample_input,
    do: %{
      "id" => "rcpt_example",
      "operation" => "blog:blog_post:publish",
      "status" => "failed",
      "source" => "agent",
      "stopped_at" => "db_read_back"
    }

  @impl true
  def setup_keys(context) do
    [
      Keyword.put(Questions.approver_key(context), :label, gettext("Who looks at it?")),
      [
        name: :operation,
        type: :select,
        mode: :search,
        page_size: 20,
        options: OnReceipts.operation_options(),
        label: gettext("Which operation?")
      ],
      [
        name: :by,
        type: :select,
        options: [
          {gettext("An agent's tools"), "agent"},
          {gettext("Everyone's tools"), "anyone"}
        ],
        label: gettext("Whose tools?")
      ]
    ] ++ Questions.card_keys()
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [
        %{
          "type" => "event",
          "settings" => %{"event" => Finished.event(), "only_when" => only_when(answers)}
        }
      ],
      "groups" => [%{"key" => "ask", "name" => gettext("Ask a person"), "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "look",
          "group" => "ask",
          "type" => "approval",
          "name" => gettext("Look at the change"),
          "settings" =>
            answers
            |> Questions.card(
              gettext(
                "The tool answered, but the CMS did not verify the change. Is it all right?"
              )
            )
            |> Map.merge(%{"title" => "{{input.operation}}", "body" => said()})
        }
      ]
    }
  end

  defp said do
    Enum.join(
      [
        gettext("What the CMS found:") <> " {{input.status}}",
        gettext("It stopped at:") <> " {{input.stopped_at}}",
        gettext("The record:") <> " {{input.subject_id}}",
        gettext("The receipt:") <> " {{input.id}}"
      ],
      "\n"
    )
  end

  defp only_when(answers) do
    [
      ~s(status is not "verified"),
      answers.by == "agent" && ~s(source is "agent"),
      answers.operation not in [nil, ""] && ~s(operation is "#{answers.operation}")
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" and ")
  end
end
