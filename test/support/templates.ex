# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.Templates do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.Templates.Ping]}}
end

defmodule MishkaAutomation.Test.Templates.Ping do
  @moduledoc """
  A template of a test extension: by hand, ask who it names, then wait a second. It asks for the
  approver and a note, and needs a connection named "Probe API".
  """
  alias MishkaAutomation.Templates.Questions

  defmodule Asks do
    @moduledoc false
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :seconds, integer(), default: 1, derives: "validate(integer, min_len=1, max_len=60)"
    end
  end

  use MishkaAutomation.Template,
    key: "test_ext.ping",
    label: "Ping a person",
    summary: "Asks a person, then waits a moment.",
    settings: __MODULE__.Asks,
    group: "Testing",
    source: "Test extension",
    icon: "bell",
    tint: :blue,
    needs: [%{kind: :connection, name: "Probe API", help: "To probe.", connection_kind: "bearer"}]

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go on?", "answered_by" => [answers.approver]}
        },
        %{
          "id" => "pause",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait a moment",
          "settings" => %{"seconds" => answers.seconds}
        }
      ]
    }
  end

  @impl true
  def setup_keys(context) do
    [
      Questions.approver_key(context),
      [name: :seconds, type: :number, label: "Seconds", required: true]
    ]
  end
end
