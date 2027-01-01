# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.DailyDigest do
  @moduledoc """
  "Daily digest" (#156), the version with no AI: every morning it reads the site's records through
  a tool of the Library (`MishkaAutomation.StepType.ToolCall`, the posts of the blog through
  `blog:blog_post:read`, which Mishka Blog declares, unless the person picks another tool that
  reads), only those made since the last digest it sent (`MishkaAutomation.StepType.Since`; the
  schedule's `since`, a day back, for its first),
  at most 20 of them, counts them and joins their titles with no code, ending with "and N more"
  when there were more
  (`MishkaAutomation.StepType.Transform`), and sends one email
  (`MishkaAutomation.StepType.SendEmail`). A site, or a rule of the hub, may have the tool ask first,
  a read too (`MishkaAutomation.Hub.Rules`): refused, the run says in its log that no digest was
  sent, and why, and ends there. It asks whom the email goes to, the tool it reads (picked from the
  site's own, and asked in the open when the site has no Mishka Blog) and the field it lists, and the schedule (`MishkaAutomation.Template.Questions`). An AI summary is a later version.
  """

  defmodule Asks do
    @moduledoc "Its questions: whom the digest goes to, the tool it reads and when it starts."
    use GuardedStruct

    alias MishkaAutomation.StepType.SendEmail.Recipients
    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :to, String.t(),
        default: "editors@example.com",
        derives: "sanitize(trim) validate(string, not_empty, max_len=320)"

      field :tool, String.t(),
        default: "blog:blog_post:read",
        derives:
          "sanitize(trim, downcase) validate(string, max_len=160, regex=^[a-z0-9_]+(:[a-z0-9_]+)+$)"

      field :field, String.t(),
        default: "title",
        derives: "sanitize(trim) validate(string, not_empty, max_len=80, regex=^[A-Za-z0-9_]+$)"

      field :how_often, String.t(),
        default: "day",
        derives: "sanitize(trim) validate(string, regex=^(15m|hour|day|week|cron)$)"

      field :cron, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"

      field :timezone, String.t(),
        default: "site",
        derives: "sanitize(trim) validate(string, not_empty, max_len=64)"

      field :missed, String.t(),
        default: "once",
        derives: "sanitize(trim) validate(enum=String[once::skip::each])"
    end

    @doc false
    def check(attrs) do
      with {:ok, attrs} <- receiver(attrs), do: Questions.check_schedule(attrs)
    end

    # Whom the step it makes would refuse, said under the question.
    defp receiver(attrs) do
      case attrs |> Questions.given(:to) |> to_string() |> Recipients.refused() do
        nil -> {:ok, attrs}
        sentence -> {:error, %{field: :to, action: :email, message: sentence}}
      end
    end
  end

  use MishkaAutomation.Template,
    key: "daily_digest",
    label: "Daily digest",
    summary: "Every night it gathers the day's records and sends one email that lists them.",
    settings: Asks,
    group: "Content",
    source: "Core",
    icon: "mail",
    tint: :blue

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Template.Questions
  alias MishkaAutomation.Tools

  @usual_tool "blog:blog_post:read"

  # The records the email lists; the rest are counted, "and N more".
  @listed 20

  @impl true
  def setup_keys(context) do
    tools = readers(context[:site_id])

    [
      [
        name: :to,
        type: :text,
        label: gettext("Who gets the digest?"),
        placeholder: "editors@example.com",
        required: true
      ],
      [
        name: :tool,
        type: :select,
        mode: :search,
        page_size: 20,
        options: tools,
        label: gettext("Which tool reads the records?"),
        placeholder: gettext("Search the tools by name or key"),
        required: true,
        more: offered?(tools)
      ],
      [
        name: :field,
        type: :text,
        label: gettext("Which field of a record does the email list?"),
        placeholder: "title",
        more: true
      ]
    ] ++ Questions.schedule_keys(context)
  end

  @impl true
  @doc "No tool yet on a site whose extensions have not got the one it usually reads through."
  def first_answers(context) do
    case context[:site_id] |> readers() |> offered?() do
      true -> %{}
      false -> %{"tool" => ""}
    end
  end

  defp offered?(tools), do: Enum.any?(tools, fn {_name, key} -> key == @usual_tool end)

  # The site's tools that read records, as the Setup of a tool step names them.
  defp readers(site_id) do
    for %{name: name, risk: :read, resource: resource} = tool <- Catalog.library(site_id),
        Tools.records_hold(tool) != [],
        do: {"#{Tools.readable(name, resource)} · #{name}", name}
  end

  @impl true
  def describe(answers) do
    gettext("{$when} it sends {$to} the day's records in one email.",
      when: Questions.schedule_words(answers),
      to: answers.to
    )
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => describe(answers)},
      "triggers" => [%{"type" => "schedule", "settings" => Questions.schedule(answers)}],
      "groups" => [
        %{"key" => "gather", "name" => gettext("Gather the records"), "x" => 0, "y" => 0},
        %{"key" => "send_digest", "name" => gettext("Send the digest"), "x" => 360, "y" => 0},
        %{"key" => "no_digest", "name" => gettext("No digest"), "x" => 360, "y" => 300}
      ],
      "steps" => [
        %{
          "id" => "read",
          "group" => "gather",
          "type" => "cms.tool_call",
          "name" => gettext("Read the records"),
          "settings" => %{
            "tool" => answers.tool,
            "args" => %{},
            "since" => "{{input.since}}",
            "since_done" => "send",
            "limit" => @listed
          }
        },
        %{
          "id" => "sum",
          "group" => "send_digest",
          "type" => "data.transform",
          "name" => gettext("Count them and list their titles"),
          "settings" => %{
            "set" => %{
              "count" => %{"path" => "steps.read.output.count"},
              "titles" => %{
                "join" => "steps.read.output.records",
                "field" => answers.field,
                "with" => "\n",
                "total" => "steps.read.output.count"
              }
            }
          }
        },
        %{
          "id" => "send",
          "group" => "send_digest",
          "type" => "cms.send_email",
          "name" => gettext("Send the digest"),
          "settings" => %{
            "to" => answers.to,
            "subject" => gettext("Today on the site"),
            "body" =>
              gettext("Records today: \\{\\{steps.sum.output.count\\}\\}") <>
                "\n\n{{steps.sum.output.titles}}"
          }
        },
        %{
          "id" => "refused",
          "group" => "no_digest",
          "type" => "flow.log",
          "name" => gettext("Say why there is no digest"),
          "settings" => %{
            "level" => "warn",
            "message" =>
              gettext("No digest was sent. A person refused the read:") <>
                " {{steps.read.output.note}}"
          }
        }
      ],
      "pipes" => [
        %{"from" => "gather", "to" => "send_digest"},
        %{
          "from" => "gather",
          "to" => "no_digest",
          "on" => "rejected",
          "label" => gettext("Refused")
        }
      ]
    }
  end
end
