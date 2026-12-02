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
  @behaviour MishkaAutomation.Template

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

  @impl true
  def key, do: "test_ext.ping"
  @impl true
  def label, do: "Ping a person"
  @impl true
  def summary, do: "Asks a person, then waits a moment."
  @impl true
  def settings, do: __MODULE__.Asks
  @impl true
  def group, do: "Testing"
  @impl true
  def source, do: "Test extension"
  @impl true
  def icon, do: "bell"
  @impl true
  def tint, do: :blue

  @impl true
  def needs,
    do: [%{kind: :connection, name: "Probe API", help: "To probe.", connection_kind: "bearer"}]

  @impl true
  def sample_input, do: %{}

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => label()},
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
