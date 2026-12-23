# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.PluginSettingsTest do
  @moduledoc """
  What a plugin sets a step to holds for every part of a step that works in parts (#311): the
  plugin is told once, each part reads what it set, and the step run keeps it sealed.
  """
  # A plugin is one for the whole node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.PluginSettings
  alias MishkaAutomation.StepRun

  doctest PluginSettings

  defmodule Parts do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.parts",
      label: "Parts",
      summary: "Works in three parts.",
      kind: :tool,
      effect: :none,
      repeat: :harmless,
      outcomes: ["ok"],
      settings: MishkaAutomation.Engine.PluginSettingsTest.Parts.Settings

    defmodule Settings do
      @moduledoc false
      use GuardedStruct

      guardedstruct authorized_fields: true do
        field :most, integer(), default: 900, derives: "validate(optional=[integer])"
      end
    end

    @impl Jido.Action
    def run(%{settings: %{most: most}}, context) do
      part = get_in(context, [:checkpoint, "part"]) || 1
      send(:plugin_settings_test, {:part, part, most})

      case part do
        3 -> {:ok, %{outcome: "ok", output: %{"part" => part}}}
        _more -> {:ok, %{continue: %{"part" => part + 1}}}
      end
    end
  end

  defmodule PartSteps do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [Parts]}}
  end

  defmodule Shorter do
    @moduledoc false
    def call(%{step: %{"type" => "test.parts"}} = data) do
      send(:plugin_settings_test, :told)
      {:reply, put_in(data, [:step, "settings", "most"], 200)}
    end

    def call(data), do: {:reply, data}
  end

  setup do
    Process.register(self(), :plugin_settings_test)
    :ok = plug_in(:step_types, PartSteps)
  end

  setup :automation_site

  defp run!(ctx) do
    draft = %{
      "meta" => %{"name" => "Parts"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [%{"id" => "p", "type" => "test.parts", "name" => "Parts", "group" => "g"}]
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
    [step_run] = Ash.read!(StepRun, tenant: ctx.site.id, authorize?: false)
    step_run
  end

  defp parts(told \\ []) do
    receive do
      {:part, part, most} -> parts([{part, most} | told])
    after
      0 -> Enum.reverse(told)
    end
  end

  test "each of three parts runs with what the plugin set, and the plugin is told once", ctx do
    :ok = plug_in("automation:step:before_run", Shorter)
    step_run = run!(ctx)

    assert parts() == [{1, 200}, {2, 200}, {3, 200}]
    assert_received :told
    refute_received :told

    assert PluginSettings.open(step_run) == %{"most" => 200}
    refute step_run.plugin_settings =~ "200"
    refute :plugin_settings in Enum.map(Ash.Resource.Info.public_attributes(StepRun), & &1.name)
  end

  test "a step no plugin changed keeps nothing, and its parts run with its own settings", ctx do
    step_run = run!(ctx)
    assert parts() == [{1, 900}, {2, 900}, {3, 900}]
    assert step_run.plugin_settings == nil
  end
end
