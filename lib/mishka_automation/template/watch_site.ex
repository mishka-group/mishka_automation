# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.WatchSite do
  @moduledoc """
  "Watch a site and tell a person": every 15 minutes it checks one web address, and when the
  answer is not well (a bad status, too slow, unreachable) it asks a person to look. Asks for the
  address and who is told.
  """

  defmodule Asks do
    @moduledoc "Its questions: the address it watches and who is told."
    use GuardedStruct

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :address, String.t(),
        default: "https://example.com",
        derives: "sanitize(trim) validate(string, not_empty, max_len=2048)"

      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"
    end

    @doc false
    def check(%{address: url} = attrs) do
      case MishkaAutomation.StepType.Net.url_setting(%{url: url}) do
        {:ok, _checked} -> {:ok, attrs}
        {:error, error} -> {:error, %{error | field: :address}}
      end
    end

    def check(attrs), do: {:ok, attrs}
  end

  use MishkaAutomation.Template,
    key: "watch_site",
    label: "Watch a site and tell a person",
    summary:
      "Every 15 minutes it checks a web address. When the answer is slow or wrong, a person is asked to look.",
    settings: Asks,
    group: "Monitoring",
    source: "Core",
    icon: "pulse",
    tint: :green

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def setup_keys(context) do
    [
      [
        name: :address,
        type: :text,
        label: gettext("Which address does it watch?"),
        placeholder: "https://example.com",
        required: true
      ],
      Questions.approver_key(context)
    ]
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [
        %{
          "type" => "schedule",
          "settings" => %{"cron" => "*/15 * * * *", "timezone" => "Etc/UTC"}
        }
      ],
      "groups" => [
        %{"key" => "watch", "name" => gettext("Check the site"), "x" => 0, "y" => 0},
        %{"key" => "tell", "name" => gettext("Tell a person"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "watch",
          "type" => "health_check",
          "name" => gettext("Check the address"),
          "settings" => %{"url" => answers.address, "max_latency_ms" => 2000}
        },
        %{
          "id" => "tell",
          "group" => "tell",
          "type" => "approval",
          "name" => gettext("Ask a person to look"),
          "settings" => %{
            "prompt" =>
              gettext("%{address} does not answer well. Look at it, then approve to close this.",
                address: answers.address
              ),
            "answered_by" => [answers.approver]
          }
        }
      ],
      "pipes" => [
        %{
          "from" => "watch",
          "to" => "tell",
          "on" => "unhealthy",
          "label" => gettext("Not well"),
          "tone" => "no"
        }
      ]
    }
  end
end
