# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.WelcomeEmail do
  @moduledoc """
  "Welcome email" (#156): when a person signs up on the site (the core's
  `cms_core:user:after_register_with_password`), it sends them one email through the site's mail
  provider (`MishkaAutomation.StepType.SendEmail`). It asks for the email's subject and text, where
  `{{input.email}}` and any other field the event hands may be written in.
  """

  defmodule Asks do
    @moduledoc "Its questions: the welcome email's subject and text."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :subject, String.t(),
        default: "Welcome",
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :body, String.t(),
        default:
          "Hello,\n\nThank you for signing up with {{input.email}}. We are glad you are here.",
        derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"
    end
  end

  @event "cms_core:user:after_register_with_password"

  use MishkaAutomation.Template,
    key: "welcome_email",
    label: "Welcome email",
    summary: "When a person signs up on the site, it sends them a welcome email.",
    settings: Asks,
    group: "People",
    source: "Core",
    icon: "mail",
    tint: :green

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The CMS event it starts on."
  @spec event() :: String.t()
  def event, do: @event

  @impl true
  def sample_input, do: %{"email" => "ana@example.org"}

  @impl true
  def setup_keys(_context) do
    [
      [name: :subject, type: :text, label: gettext("Subject of the email"), required: true],
      [name: :body, type: :textarea, label: gettext("Text of the email"), required: true]
    ]
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [%{"type" => "event", "settings" => %{"event" => @event}}],
      "groups" => [%{"key" => "send", "name" => gettext("Send the email"), "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "welcome",
          "group" => "send",
          "type" => "cms.send_email",
          "name" => gettext("Send the welcome email"),
          "settings" => %{
            "to" => "{{input.email}}",
            "subject" => answers.subject,
            "body" => answers.body
          }
        }
      ]
    }
  end
end
