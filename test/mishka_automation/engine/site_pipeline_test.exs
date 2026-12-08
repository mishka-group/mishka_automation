# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SitePipelineTest do
  @moduledoc """
  The Settings page's Plugins and Step pipeline parts are what the engine obeys
  (`MishkaAutomation.Settings.Installed`, `MishkaAutomation.Settings.Pipeline`,
  `MishkaAutomation.Engine.Hooks`): the plugins are listed from the installer's registry; a
  package switched off on a site is not called on that site's runs (before a start and around a
  step) while other sites still call it; the saved order is the order the hooks run in; a hook
  switched off is skipped; a hook may change what a step is set to and what it answered; each
  event's run is told through telemetry.
  """

  # `plug_in/3` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Settings.{Installed, Pipeline}
  alias MishkaAutomation.Test.Work

  @before "automation:step:before_run"
  @after_run "automation:step:after_run"
  @package "quiet_hours_test"

  defmodule First do
    @moduledoc false
    def call(%{step: step} = data) do
      send(:site_pipeline_test, {:hook, :first, step["id"]})
      {:reply, data}
    end
  end

  defmodule Second do
    @moduledoc false
    def call(%{step: step} = data) do
      send(:site_pipeline_test, {:hook, :second, step["id"]})
      {:reply, data}
    end
  end

  defmodule SetNote do
    @moduledoc false
    def call(%{step: step} = data),
      do:
        {:reply,
         %{data | step: Map.put(step, "settings", Map.put(step["settings"] || %{}, "note", "x"))}}
  end

  defmodule SeeNote do
    @moduledoc false
    def call(%{step: step, output: output} = data) do
      send(:site_pipeline_test, {:settings, step["settings"]})
      {:reply, %{data | output: Map.put(output, "plugin", "changed by a plugin")}}
    end
  end

  defmodule Refuse do
    @moduledoc false
    def call(data), do: {:reply, :halt, %{data | refuse: "Quiet hours: no runs now."}}
  end

  setup do
    Process.register(self(), :site_pipeline_test)
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  setup :automation_site

  defp workflow!(ctx) do
    draft = %{
      "meta" => %{"name" => "Pipeline"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "a", "name" => "a"}],
      "steps" => [
        %{
          "id" => "a",
          "type" => "test.work",
          "name" => "a",
          "group" => "a",
          "retry" => %{"max_attempts" => 1}
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp run!(ctx, workflow \\ nil) do
    workflow = workflow || workflow!(ctx)
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  defp hooks_told do
    {:messages, messages} = Process.info(self(), :messages)
    for {:hook, which, _step} <- messages, do: which
  end

  test "the plugins are the installer's: a package with hooks on Automation's events is listed",
       ctx do
    :ok = plug_in(@before, First, %{extension: :quiet_hours_test, priority: 20})

    [engine | rest] = Installed.list(ctx.site.id)
    assert engine.id == Installed.core() and engine.core?

    plugin = Enum.find(rest, &(&1.id == @package))
    assert plugin.events == [@before]
    assert plugin.used == :all
    assert [%{module: First, priority: 20, name: "First"}] = plugin.hooks
    refute plugin.sample?
    assert Installed.on?(plugin, ctx.site.id)
    assert Enum.any?(rest, & &1.sample?)

    assert [%{key: key, plugin: @package, sample?: false}] =
             Enum.filter(Pipeline.hooks(ctx.site.id).before, &(&1.plugin == @package))

    assert key == inspect(First)
  end

  test "each place lists its hooks by priority, the engine's acts at theirs, as the design does",
       ctx do
    :ok = plug_in(@after_run, Second, %{extension: :quiet_hours_test, priority: 25})

    keys = fn place -> Enum.map(Pipeline.hooks(ctx.site.id)[place], & &1.key) end

    assert keys.(:after) == [
             "checks.run",
             "automation.save_output",
             inspect(Second),
             "ai.cost",
             "knowledge.memory",
             "channels.tell"
           ]

    assert keys.(:error) == ["automation.retry", "ai.fallback", "recovery.undo", "recovery.ask"]
    assert "automation.act_as" == hd(keys.(:before))

    for hook <- Pipeline.hooks(ctx.site.id).error, hook.sample? do
      refute hook.lock?
      refute hook.by == "the engine"
    end
  end

  test "a plugin still to come shows its version, and one counting bots says bots", ctx do
    plugins = Installed.list(ctx.site.id)

    assert Enum.all?(Enum.filter(plugins, & &1.sample?), &(&1.version == "0.0.1"))

    bots = Enum.find(plugins, &(&1.id == "mishka_automation_bots"))
    assert MishkaAutomationWeb.Settings.Plugins.used(bots, 40) == "12 bots"
  end

  test "a package switched off on a site is not called there, and still is on another site",
       ctx do
    :ok = plug_in(@before, First, %{extension: :quiet_hours_test})
    other = automation_site(%{})

    assert {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, @package, false)
    refute Installed.on?(Installed.fetch(@package, ctx.site.id), ctx.site.id)
    assert Pipeline.chain(@before, ctx.site.id) == []

    assert run!(ctx).state == :succeeded
    assert hooks_told() == []

    assert run!(other).state == :succeeded
    assert hooks_told() == [:first]

    assert {:error, :refused} = Installed.set(ctx.admin, ctx.site.id, Installed.core(), false)
  end

  test "a package switched off is skipped before a run starts too", ctx do
    :ok = plug_in("automation:run:before_start", Refuse, %{extension: :quiet_hours_test})
    workflow = workflow!(ctx)

    assert {:error, error} = MishkaAutomation.start_run(%{workflow_id: workflow.id}, opts(ctx))
    assert Exception.message(error) =~ "Quiet hours"

    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, @package, false)
    assert {:ok, _run} = MishkaAutomation.start_run(%{workflow_id: workflow.id}, opts(ctx))
  end

  test "the saved order is the order the hooks run in, and a hook switched off is skipped", ctx do
    :ok = plug_in(@before, First, %{priority: 10})
    :ok = plug_in(@before, Second, %{priority: 60})
    ref = watch_telemetry([Hooks.ran_event()])
    workflow = workflow!(ctx)

    assert Pipeline.chain(@before, ctx.site.id) == :installer
    run!(ctx, workflow)
    assert hooks_told() == [:first, :second]

    assert_received {[:mishka_cms, :automation_step_hook, :ran], ^ref, %{duration: _},
                     %{event: @before, chain: :installer, outcome: :go}}

    %{before: before} = Pipeline.hooks(ctx.site.id)
    {first, rest} = Enum.split_with(before, &(&1.key == inspect(First)))
    moved = rest ++ first
    assert {:ok, _saved} = Pipeline.save(ctx.admin, ctx.site.id, %{before: moved})

    assert Pipeline.chain(@before, ctx.site.id) == [Second, First]
    flush_hooks()
    run!(ctx, workflow)
    assert hooks_told() == [:second, :first]
    assert_received {[:mishka_cms, :automation_step_hook, :ran], ^ref, _, %{chain: :site}}

    off = Enum.map(moved, &if(&1.key == inspect(Second), do: %{&1 | on?: false}, else: &1))
    assert {:ok, _saved} = Pipeline.save(ctx.admin, ctx.site.id, %{before: off})
    flush_hooks()
    run!(ctx, workflow)
    assert hooks_told() == [:first]
    refute Enum.find(Pipeline.hooks(ctx.site.id).before, &(&1.key == inspect(Second))).on?

    assert Pipeline.chain(@before, create_site!().id) == :installer
  end

  test "a hook changes what a step is set to, and another changes what it answered", ctx do
    :ok = plug_in(@before, SetNote)
    :ok = plug_in(@after_run, SeeNote)

    run = run!(ctx)

    assert run.state == :succeeded
    assert_received {:settings, %{"note" => "x"}}
    assert inspect(run.data) =~ "changed by a plugin"
  end

  defp flush_hooks do
    receive do
      {:hook, _which, _step} -> flush_hooks()
    after
      0 -> :ok
    end
  end
end
