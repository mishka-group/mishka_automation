# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.WatchSite do
  @moduledoc """
  "Watch a site and tell a person": on a schedule (every 15 minutes unless the person picks
  another) it checks one web address, and when the answer is not well (a bad status, too slow,
  unreachable, missing a text) it asks a person to look. It asks for the address and who is told,
  and under "More options" for every other setting its steps take: the schedule's time zone and
  missed times, the status codes that count as well, how slow is too slow, a text the answer must
  hold, and the card's text, end time and what happens when nobody answers
  (`MishkaAutomation.Template.Questions`).
  """

  defmodule Asks do
    @moduledoc "Its questions: the address it watches, who is told, and how each step is set."
    use GuardedStruct

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :address, String.t(),
        default: "https://example.com",
        derives: "sanitize(trim) validate(string, not_empty, max_len=2048)"

      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :how_often, String.t(),
        default: "15m",
        derives: "sanitize(trim) validate(string, regex=^(15m|hour|day|week|cron)$)"

      field :cron, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"

      field :timezone, String.t(),
        default: "site",
        derives: "sanitize(trim) validate(string, not_empty, max_len=64)"

      field :missed, String.t(),
        default: "once",
        derives: "sanitize(trim) validate(enum=String[once::skip::each])"

      field :expect_status, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=120])"

      field :max_latency_ms, integer(),
        default: 2_000,
        derives: "validate(integer, min_len=10, max_len=60000)"

      field :contains, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])"

      field :prompt, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

      field :timeout_hours, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=720])"

      field :on_timeout, String.t(),
        default: "reject",
        derives: "sanitize(trim) validate(enum=String[reject::approve::fail])"
    end

    @doc false
    def check(attrs) do
      with {:ok, attrs} <- address(attrs),
           {:ok, attrs} <- Questions.check_schedule(attrs) do
        Questions.check_statuses(attrs)
      end
    end

    defp address(attrs) do
      case Questions.given(attrs, :address) do
        url when is_binary(url) ->
          case MishkaAutomation.StepType.Net.url_setting(%{url: url}) do
            {:ok, _checked} -> {:ok, attrs}
            {:error, error} -> {:error, %{error | field: :address}}
          end

        _default ->
          {:ok, attrs}
      end
    end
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
    ] ++ Questions.schedule_keys(context) ++ Questions.check_keys() ++ Questions.card_keys()
  end

  @impl true
  def describe(answers) do
    gettext(
      "{$when} it checks {$address}. When the answer is slow or wrong, a person is asked to look.",
      when: Questions.schedule_words(answers),
      address: answers.address
    )
  end

  @impl true
  def draft(answers) do
    info = info()

    prompt =
      gettext("{$address} does not answer well. Look at it, then approve to close this.",
        address: answers.address
      )

    %{
      "meta" => %{"name" => info.label, "description" => describe(answers)},
      "triggers" => [%{"type" => "schedule", "settings" => Questions.schedule(answers)}],
      "groups" => [
        %{"key" => "watch", "name" => gettext("Check the site"), "x" => 0, "y" => 0},
        %{"key" => "notify", "name" => gettext("Tell a person"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "check",
          "group" => "watch",
          "type" => "health_check",
          "name" => gettext("Check the address"),
          "settings" => Questions.check(answers, %{"url" => answers.address}),
          "sandbox" => %{"mode" => "run"}
        },
        %{
          "id" => "tell",
          "group" => "notify",
          "type" => "approval",
          "name" => gettext("Ask a person to look"),
          "settings" => Questions.card(answers, prompt)
        }
      ],
      "pipes" => [
        %{
          "from" => "watch",
          "to" => "notify",
          "on" => "unhealthy",
          "label" => gettext("Not well")
        }
      ]
    }
  end
end
