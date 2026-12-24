# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Template.PostDeploy do
  @moduledoc """
  "Post-deploy check" (#40): the place that deploys the site calls its address, it waits until the new
  version is up, and checks the live site (`MishkaAutomation.StepType.HealthCheck`). When the answer is
  not well, that comes back as a new signal (`deploy.failed` unless the person names another), which
  starts every workflow that listens for it, and a person is told.

  A deploy tool rarely signs its calls, so the start keeps its secret in the webhook's address; the
  person copies it from the workflow's Triggers. What the call holds is not read.
  """

  defmodule Asks do
    @moduledoc "Its questions: the live address, who is told, how long it waits and what is well."
    use GuardedStruct, fragments: [MishkaAutomation.Template.Asks.Approver]

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :address, String.t(),
        default: "https://example.com",
        derives: "sanitize(trim) validate(string, not_empty, max_len=2048)"

      field :wait_seconds, integer(),
        default: 30,
        derives: "validate(integer, min_len=1, max_len=3600)"

      field :signal, String.t(),
        default: "deploy.failed",
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"

      field :expect_status, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=120])"

      field :max_latency_ms, integer(),
        default: 5_000,
        derives: "validate(integer, min_len=10, max_len=60000)"

      field :contains, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])"
    end

    @doc false
    def check(attrs) do
      with {:ok, attrs} <- Questions.web_address(attrs, :address),
           do: Questions.check_statuses(attrs)
    end
  end

  use MishkaAutomation.Template,
    key: "post_deploy",
    label: "Post-deploy check",
    summary: "Checks the live site after a deploy. A failure comes back as a new signal.",
    settings: Asks,
    group: "Engineering",
    source: "Engineering",
    icon: "pulse",
    tint: :green,
    usual_cost: "no model cost"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def setup_keys(context) do
    [
      [
        name: :address,
        type: :text,
        label: gettext("Which address does it check?"),
        placeholder: "https://example.com",
        required: true
      ],
      Questions.approver_key(context) |> Keyword.put(:label, gettext("Who is told?")),
      [
        name: :wait_seconds,
        type: :number,
        label: gettext("How many seconds until the new version is up?")
      ],
      [
        name: :signal,
        type: :text,
        label: gettext("Which signal does a failure send?"),
        placeholder: "deploy.failed",
        more: true
      ]
    ] ++ Questions.check_keys()
  end

  @impl true
  def describe(answers) do
    gettext(
      "After a deploy it checks {$address}. When the answer is slow or wrong, it sends the signal {$signal} and tells a person.",
      address: answers.address,
      signal: answers.signal
    )
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label, "description" => describe(answers)},
      "triggers" => [%{"type" => "webhook", "settings" => %{"verify" => "address"}}],
      "groups" => [
        %{"key" => "live", "name" => gettext("Check the live site"), "x" => 0, "y" => 0},
        %{"key" => "failed", "name" => gettext("Say it failed"), "x" => 360, "y" => 0},
        %{"key" => "well", "name" => gettext("All is well"), "x" => 360, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" => [
        %{
          "from" => "live",
          "to" => "failed",
          "on" => "unhealthy",
          "label" => gettext("Not well"),
          "tone" => "no"
        },
        %{"from" => "live", "to" => "well", "on" => "healthy", "label" => gettext("Well")}
      ]
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "settle",
        "group" => "live",
        "type" => "delay",
        "name" => gettext("Wait until it is up"),
        "settings" => %{"mode" => "for", "seconds" => answers.wait_seconds}
      },
      %{
        "id" => "check",
        "group" => "live",
        "type" => "health_check",
        "name" => gettext("Check the address"),
        "settings" => Questions.check(answers, %{"url" => answers.address})
      },
      %{
        "id" => "signal",
        "group" => "failed",
        "type" => "signal",
        "name" => gettext("Send the signal"),
        "settings" => %{
          "name" => answers.signal,
          "data" => %{
            "address" => "{{steps.check.output.url}}",
            "status" => "{{steps.check.output.status}}",
            "reason" => "{{steps.check.output.reason}}"
          }
        }
      },
      %{
        "id" => "tell",
        "group" => "failed",
        "type" => "cms.notify",
        "name" => gettext("Tell a person"),
        "settings" => %{
          "to" => [answers.approver],
          "title" => gettext("The site is not well after a deploy"),
          "text" => "{{steps.check.output.url}}\n{{steps.check.output.reason}}"
        }
      },
      %{
        "id" => "all_well",
        "group" => "well",
        "type" => "flow.log",
        "name" => gettext("Say all is well"),
        "settings" => %{
          "level" => "info",
          "message" => gettext("The site is well after the deploy.")
        }
      }
    ]
  end
end
