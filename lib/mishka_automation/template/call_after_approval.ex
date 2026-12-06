# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.CallAfterApproval do
  @moduledoc """
  "Call a service after one approval": started by hand with a message, it asks a person, and once
  they approve it sends the message to another service. The service signs in through the site's
  connection "The service" (`MishkaAutomation.Connection`), which the page asks to connect: the
  template holds its name, never its secret. Asks for who approves and the path it calls.
  """

  @connection "The service"

  defmodule Asks do
    @moduledoc "Its questions: who approves, and the path of the service it calls."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :path, String.t(),
        default: "/hooks/automation",
        derives: "sanitize(trim) validate(string, not_empty, max_len=500, regex=^/)"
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

  @doc "The name of the connection it calls the service with."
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
      ]
    ]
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
        %{"key" => "call", "name" => gettext("Call the service"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "approve",
          "group" => "ask",
          "type" => "approval",
          "name" => gettext("Approve the call"),
          "settings" => %{
            "prompt" => gettext("Send this message to the service?"),
            "answered_by" => [answers.approver]
          }
        },
        %{
          "id" => "call",
          "group" => "call",
          "type" => "http",
          "name" => gettext("Send the message"),
          "settings" => %{
            "method" => "POST",
            "connection" => @connection,
            "url" => answers.path,
            "body" => ~s({"source": "mishka-automation"})
          }
        }
      ],
      "pipes" => [
        %{
          "from" => "ask",
          "to" => "call",
          "on" => "approved",
          "label" => gettext("Approved"),
          "tone" => "ok"
        }
      ]
    }
  end
end
