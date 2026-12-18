# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.CallAfterApproval do
  @moduledoc """
  "Call a service after one approval": started by hand with a message, it asks a person, and once
  they approve it sends the message to another service. The service signs in through a connection
  of the site (`MishkaAutomation.Connection`), "The service" unless the person picks one the site
  has, which the page asks to connect: the template holds its name, never its secret. It asks who
  approves and the path it calls, and under "More options" which connection, the method, the
  body, and the card's text, end time and what happens when nobody answers
  (`MishkaAutomation.Template.Questions`).
  """

  @connection "The service"

  defmodule Asks do
    @moduledoc "Its questions: who approves, the call it makes and the card it opens."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :path, String.t(),
        default: "/hooks/automation",
        derives: "sanitize(trim) validate(string, not_empty, max_len=500, regex=^/)"

      field :connection, String.t(),
        default: "The service",
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :method, String.t(),
        default: "POST",
        derives: "sanitize(trim, upcase) validate(enum=String[POST::PUT::PATCH::GET::DELETE])"

      field :body, String.t(),
        default: "{\"source\": \"mishka-automation\"}",
        derives: "validate(optional=[string, max_len=100000])"

      field :prompt, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

      field :timeout_hours, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=720])"

      field :on_timeout, String.t(),
        default: "reject",
        derives: "sanitize(trim) validate(enum=String[reject::approve::fail])"
    end
  end

  use MishkaAutomation.Template,
    key: "call_after_approval",
    label: "Call a service after one approval",
    summary:
      "Started by hand with a message. A person approves it, then it sends the message to another service.",
    settings: Asks,
    group: "Operations",
    source: "Core",
    icon: "send",
    tint: :lavender,
    needs: [
      %{
        kind: :connection,
        name: @connection,
        help: "The address of the service and its token",
        connection_kind: "bearer"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @doc "The name of the connection it calls the service with, unless the person picks another."
  @spec connection() :: String.t()
  def connection, do: @connection

  @impl true
  def sample_input, do: %{"message" => gettext("A message to try it with")}

  @impl true
  def setup_keys(context) do
    [
      Questions.approver_key(context),
      [
        name: :path,
        type: :text,
        label: gettext("Which path of the service does it call?"),
        placeholder: "/hooks/automation",
        required: true
      ],
      Questions.service_key(context, @connection),
      [
        name: :method,
        type: :select,
        options: ~w(POST PUT PATCH GET DELETE),
        label: gettext("Method"),
        more: true
      ],
      [
        name: :body,
        type: :textarea,
        label: gettext("What it sends"),
        placeholder: ~s({"source": "mishka-automation"}),
        more: true
      ]
    ] ++ Questions.card_keys()
  end

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [%{"type" => "manual"}],
      "inputs" => %{
        "fields" => [
          %{
            "name" => "message",
            "type" => "string",
            "label" => gettext("Message"),
            "required" => true
          }
        ]
      },
      "groups" => [
        %{"key" => "ask", "name" => gettext("Ask first"), "x" => 0, "y" => 0},
        %{"key" => "call_service", "name" => gettext("Call the service"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "approve",
          "group" => "ask",
          "type" => "approval",
          "name" => gettext("Approve the call"),
          "settings" => Questions.card(answers, gettext("Send this message to the service?"))
        },
        %{
          "id" => "call",
          "group" => "call_service",
          "type" => "http",
          "name" => gettext("Send the message"),
          "settings" => %{
            "method" => answers.method,
            "connection" => answers.connection,
            "url" => answers.path,
            "body" => answers.body
          }
        }
      ],
      "pipes" => [
        %{
          "from" => "ask",
          "to" => "call_service",
          "on" => "approved",
          "label" => gettext("Approved"),
          "tone" => "ok"
        }
      ]
    }
  end
end
