# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StepTypeCase do
  @moduledoc """
  The contract of a step type (`MishkaAutomation.StepType`) as one `use` line in a developer's own
  suite:

      defmodule MyExtension.PingTest do
        use MishkaAutomation.Test.StepTypeCase,
          module: MyExtension.StepType.Ping,
          output: %{"ms" => 42}
      end

  It checks its key, label and summary, that its settings module builds (when it has one) and
  that the One step type page can list its form (`MishkaAutomation.StepType.Page.Fields`). When the
  type says what it hands on (`output/0`), its output shape must be a guarded_struct that names
  every value it holds, and the `output:` example, an output as a run of it gives one, must build
  with that shape. It checks that the context the engine hands its `run/2` names the run's site
  and the person who started it (`:site_id`, `:actor`), that a type that runs in memory
  (`memory: true`) asks no person and writes no row of ours (`repeat: :ours`), that the family
  it names (`family:`) is registered on `"automation:step_families"` by some plugin, and that no
  field of its own Setup form (`setup_form/0`) takes a name the Builder keeps for itself
  (`MishkaAutomation.Builder.SetupForm.builder_names/0`).

  A test that calls the step type's `run/2` itself hands it `context/1`, the context the engine
  hands it, so the step reads and writes as it does in a run:

      Ping.run(%{settings: nil, input: %{}}, StepTypeCase.context(site_id: site.id, actor: admin))
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)
    example = Keyword.get(opts, :output)

    quote do
      @step_type unquote(module)
      @example unquote(example)

      test "#{inspect(@step_type)} names itself as a step type" do
        unquote(__MODULE__).check_names!(@step_type)
      end

      test "#{inspect(@step_type)} says what it hands on, in a shape its output builds with" do
        unquote(__MODULE__).check_output!(@step_type, @example)
      end

      test "#{inspect(@step_type)} is handed its run's site and the person who started it" do
        unquote(__MODULE__).check_context!(@step_type)
      end

      test "#{inspect(@step_type)} runs in memory only if it asks nobody and writes no row of ours" do
        unquote(__MODULE__).check_memory!(@step_type)
      end

      test "#{inspect(@step_type)} names only a step family a plugin registers" do
        unquote(__MODULE__).check_family!(@step_type)
      end

      test "#{inspect(@step_type)} has a Setup form whose fields leave the Builder its own names" do
        unquote(__MODULE__).check_setup!(@step_type)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.Builder.{SetupForm, Typed}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Output
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaGervaz.ResourceInfo

  @doc false
  def check_names!(module) do
    assert Plugins.kind?(:step_types, module),
           "#{inspect(module)} uses MishkaAutomation.StepType"

    info = module.info()
    assert info.label != ""
    assert info.summary != ""

    case info.settings do
      nil ->
        :ok

      settings ->
        assert Code.ensure_loaded?(settings) and function_exported?(settings, :builder, 1)
    end

    for row <- Fields.rows(module), do: assert(row.label != "")
  end

  @doc false
  def check_output!(module, example) do
    case Output.of(module) do
      nil ->
        assert is_nil(example),
               "an output example is given, but #{inspect(module)} has no output/0"

      shape ->
        assert Code.ensure_loaded?(shape) and function_exported?(shape, :builder, 1),
               "output/0 is a guarded_struct module"

        assert [_ | _] = Output.entries(module), "its output shape names its values"
        assert is_binary(Output.code(module))
        example!(shape, example)
    end
  end

  @doc false
  def check_memory!(module) do
    values = Plugins.values(module)

    if values.memory do
      refute values.kind == :human, "a step that asks a person does not run in memory"

      refute values.repeat == :ours,
             "a step whose effects are rows of ours does not run in memory"
    end
  end

  @doc false
  def check_family!(module) do
    info = module.info()

    case MishkaAutomation.StepFamily.unregistered(info, Plugins.all(:step_families)) do
      nil ->
        :ok

      family ->
        flunk(
          MishkaAutomation.StepFamily.unregistered_text(info.key, family) <>
            " Add a family module of that key and a hook on that event that adds it."
        )
    end
  end

  @doc false
  def check_setup!(module) do
    fields = module |> Typed.setup_form() |> ResourceInfo.form_fields() |> Enum.map(& &1.name)
    taken = Enum.filter(fields, &(&1 in SetupForm.builder_names()))

    assert taken == [],
           "#{inspect(module)}: the Builder keeps the names #{inspect(taken)} for itself, name the fields another way"
  end

  @context_keys [:run_id, :step_id, :visit, :key, :site_id, :actor]

  @doc """
  The context the engine hands a step type's `run/2` (`MishkaAutomation.Engine.Step.given/2`),
  for a test that calls `run/2` itself. `opts` sets `:site_id` and `:actor` (nil when not given),
  and any other key of the context (`:run_id`, `:step_id`, `:visit`, `:key`, `:resume`,
  `:sandbox`).
  """
  @spec context(keyword()) :: map()
  def context(opts \\ []) do
    run_id = Keyword.get(opts, :run_id, Ecto.UUID.generate())
    step_id = Keyword.get(opts, :step_id, "step")
    visit = Keyword.get(opts, :visit, 1)

    %{run_id: run_id, step_id: step_id, visit: visit, key: "#{run_id}:#{step_id}:#{visit}"}
    |> Map.merge(opts |> Keyword.drop([:actor]) |> Map.new())
    |> MishkaAutomation.Engine.Step.given(Keyword.get(opts, :actor))
  end

  @doc false
  def check_context!(module) do
    assert Code.ensure_loaded?(module) and function_exported?(module, :run, 2),
           "#{inspect(module)} has run/2"

    given = context(site_id: Ecto.UUID.generate())

    for key <- @context_keys do
      assert Map.has_key?(given, key), "the context of #{inspect(module)}'s run/2 names #{key}"
    end

    refute Map.has_key?(given, :actor_id), "the context hands the person, not only their id"
  end

  defp example!(_shape, nil), do: :ok

  defp example!(shape, example) do
    assert {:ok, _built} = shape.builder(example),
           "the output example builds with #{inspect(shape)}"
  end
end
