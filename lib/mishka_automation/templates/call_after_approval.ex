# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Templates.CallAfterApproval do
  @moduledoc """
  "Call a service after one approval": started by hand with a message, it asks a person, and once
  they approve it sends the message to another service. The service signs in through the site's
  connection "The service" (`MishkaAutomation.Connection`), which the page asks to connect: the
  template holds its name, never its secret. Asks for who approves and the path it calls.
  """

  @behaviour MishkaAutomation.Template

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Templates.Questions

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

  @doc "The name of the connection it calls the service with."
  @spec connection() :: String.t()
  def connection, do: @connection

  @impl true
  def key, do: "call_after_approval"
  @impl true
  def label, do: gettext("Call a service after one approval")

  @impl true
  def summary,
    do:
      gettext(
        "Started by hand with a message. A person approves it, then it sends the message to another service."
      )

  @impl true
  def settings, do: Asks
  @impl true
  def group, do: gettext("Operations")
  @impl true
  def source, do: gettext("Core")
  @impl true
  def icon, do: "send"
  @impl true
  def tint, do: :lavender

  @impl true
  def needs do
    [
      %{
        kind: :connection,
        name: @connection,
        help: gettext("The address of the service and its token"),
        connection_kind: "bearer"
      }
    ]
  end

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
    %{
      "meta" => %{"name" => label(), "description" => summary()},
      "trigger" => %{"type" => "manual"},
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
            "headers" => %{"content-type" => "application/json"},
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
