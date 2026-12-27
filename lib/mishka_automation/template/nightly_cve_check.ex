# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.NightlyCveCheck do
  @moduledoc """
  "Nightly CVE check" (#156): every night it asks an advisory feed for the site's packages through
  a connection of the site ("The advisory feed" unless the person picks another; the template
  holds its name, never its secret), counts the advisories the answer lists
  (`MishkaAutomation.StepType.Transform`), and when there is one it tells the people it names in
  their bell (`MishkaAutomation.StepType.Notify`). It asks the feed's path, the list in its answer,
  who is told and the schedule (`MishkaAutomation.Template.Questions`).
  """

  @connection "The advisory feed"

  defmodule Asks do
    @moduledoc "Its questions: the feed's path and list, who is told and when it starts."
    use GuardedStruct

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :path, String.t(),
        default: "/advisories?ecosystem=Hex",
        derives: "sanitize(trim) validate(string, not_empty, max_len=500, regex=^/)"

      field :list, String.t(),
        default: "vulns",
        derives: "sanitize(trim) validate(string, not_empty, max_len=120, regex=^[A-Za-z0-9_.]+$)"

      field :connection, String.t(),
        default: "The advisory feed",
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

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
    def check(attrs), do: Questions.check_schedule(attrs)
  end

  use MishkaAutomation.Template,
    key: "nightly_cve_check",
    label: "Nightly CVE check",
    summary:
      "Every night it asks an advisory feed about the site's packages, and tells a person when one is listed.",
    settings: Asks,
    group: "Monitoring",
    source: "Core",
    icon: "shield",
    tint: :lavender,
    needs: [
      %{
        kind: :connection,
        name: @connection,
        help: "The address of the advisory feed and its key",
        connection_kind: "api_key"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @doc "The name of the connection it asks the feed with, unless the person picks another."
  @spec connection() :: String.t()
  def connection, do: @connection

  @impl true
  def setup_keys(context) do
    [
      [
        name: :path,
        type: :text,
        label: gettext("Which path of the feed does it ask?"),
        placeholder: "/advisories?ecosystem=Hex",
        required: true
      ],
      [
        name: :list,
        type: :text,
        label: gettext("Which list of the answer holds the advisories?"),
        placeholder: "vulns",
        more: true
      ],
      Questions.service_key(context, @connection),
      Map.to_list(%{Map.new(Questions.approver_key(context)) | label: gettext("Who is told?")})
    ] ++ Questions.schedule_keys(context)
  end

  @impl true
  def describe(answers) do
    gettext("{$when} it asks the advisory feed, and tells a person when a package is listed.",
      when: Questions.schedule_words(answers)
    )
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => describe(answers)},
      "triggers" => [%{"type" => "schedule", "settings" => Questions.schedule(answers)}],
      "groups" => [
        %{"key" => "ask", "name" => gettext("Ask the feed"), "x" => 0, "y" => 0},
        %{"key" => "notify", "name" => gettext("Tell a person"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "feed",
          "group" => "ask",
          "type" => "http",
          "name" => gettext("Ask the advisory feed"),
          "settings" => %{
            "method" => "GET",
            "connection" => answers.connection,
            "url" => answers.path
          }
        },
        %{
          "id" => "count",
          "group" => "ask",
          "type" => "data.transform",
          "name" => gettext("Count the advisories"),
          "settings" => %{
            "set" => %{"count" => %{"length" => "steps.feed.output.body." <> answers.list}}
          }
        },
        %{
          "id" => "listed",
          "group" => "ask",
          "type" => "condition",
          "name" => gettext("Is a package listed?"),
          "settings" => %{
            "rules" => [%{"path" => "steps.count.output.count", "op" => "gt", "value" => 0}]
          }
        },
        %{
          "id" => "tell",
          "group" => "notify",
          "type" => "cms.notify",
          "name" => gettext("Tell a person"),
          "settings" => %{
            "to" => [answers.approver],
            "title" => gettext("A package of the site is listed in an advisory"),
            "text" =>
              gettext(
                "The advisory feed lists \\{\\{steps.count.output.count\\}\\} for the site's packages."
              )
          }
        }
      ],
      "pipes" => [
        %{
          "from" => "ask",
          "to" => "notify",
          "on" => "true",
          "label" => gettext("Listed"),
          "tone" => "no"
        }
      ]
    }
  end
end
