# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.PluginCase do
  @moduledoc """
  The contract of a group rule plugin (`MishkaAutomation.Plugins`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.MajorityTest do
        use MishkaAutomation.Test.PluginCase, kind: :join_rules, module: MyExtension.JoinRules.Majority
      end

  Every kind is checked for its key (a core key, or an extension's with its name and a dot), its
  label and summary, and its settings module. Then by kind:

    * `:join_rules`: `met?/2` answers a boolean and `unmet/2` (when given) `:succeeded` or
      `:failed`, for a spread of counts, a thousand times with no database query, since the gate
      asks it under its row lock.
    * `:failure_rules`: `on_failed/2` answers `:close` or `:open` the same way, and `chain/0` is
      `:stop` or `:skip`.
    * `:group_modes`: `compile/3` of a group of two steps answers a part whose entry and exit are
      among its steps, every edge joins two of its steps, and every step it makes has a
      registered step type.
    * `:fallbacks`: `compile/2` answers an entry, and every step it makes has a registered step
      type.
    * `:card_classes`: `tone/0` is one of the design's, `confirm/0` is nil or a title and a
      button, and `claims?/1` answers a boolean for an approval and a question before steps of
      each effect, with no database query.
    * `:connection_kinds`: `sends?/0` is a boolean, and a kind that is sent answers `headers/2`
      with header names and values, all text, from its settings as they build with nothing typed
      (when they do) and a secret.
    * `:trigger_types`: `icon/0`, `source/0` and `example/0` are text, `started_by/0` is a kind
      `MishkaAutomation.Run` keeps, `title/1` and `code/2` answer text for its settings built
      from nothing (or for none), and `next_at/2`, when given, answers a later time or nil.
    * `:templates`: its group, source and icon are words, its tint one of the design's, its needs
      well formed, every question has a default, and the draft of the default answers builds
      (`MishkaAutomation.Workflow.Draft.definition/1`) with no problem, every step of a
      registered step type.
  """

  use ExUnit.CaseTemplate

  using opts do
    kind = Keyword.fetch!(opts, :kind)
    module = Keyword.fetch!(opts, :module)

    quote do
      @plugin unquote(module)
      @kind unquote(kind)

      test "#{inspect(@plugin)} names itself as a #{@kind} plugin" do
        MishkaAutomation.Test.PluginCase.check_names!(@plugin)
      end

      test "#{inspect(@plugin)} keeps the #{@kind} contract" do
        MishkaAutomation.Test.PluginCase.check!(@kind, @plugin)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.{Defaults, StepTypes}
  alias MishkaAutomation.Workflow.GroupRules

  @key ~r/^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?$/

  @doc false
  def check_names!(plugin) do
    assert is_binary(plugin.key()) and Regex.match?(@key, plugin.key()),
           "a key like \"all\" or \"ext.name\""

    assert is_binary(plugin.label())
    assert is_binary(plugin.summary())
    settings!(plugin.settings())
  end

  defp settings!(nil), do: :ok

  defp settings!(module),
    do: assert(Code.ensure_loaded?(module) and function_exported?(module, :builder, 1))

  @counts for total <- [1, 3, 5],
              ok <- 0..total,
              failed <- 0..(total - ok),
              do: %{
                total: total,
                needed: max(div(total, 2), 1),
                ok: ok,
                failed: failed,
                open: total - ok - failed
              }

  @doc false
  def check!(:join_rules, plugin) do
    pure!(fn counts ->
      assert is_boolean(plugin.met?(counts, %{}))

      if function_exported?(plugin, :unmet, 2),
        do: assert(plugin.unmet(counts, %{}) in [:succeeded, :failed])
    end)
  end

  def check!(:failure_rules, plugin) do
    assert plugin.chain() in [:stop, :skip]
    pure!(fn counts -> assert plugin.on_failed(counts, %{}) in [:close, :open] end)
  end

  def check!(:group_modes, plugin) do
    group = %{key: "probe", name: "Probe", mode: plugin.key(), rules: %{items: "input.items"}}

    members =
      for id <- ["one", "two"],
          do: %{id: id, type: "condition", name: id, group: "probe", settings: %{"rules" => []}}

    rules = GroupRules.resolve(group, %{}, Defaults.get())
    part = plugin.compile(group, members, %{rules: rules})
    ids = MapSet.new(part.steps, & &1.id)

    assert MapSet.member?(ids, part.entry) and MapSet.member?(ids, part.exit)
    assert Enum.all?(part.edges, &(MapSet.member?(ids, &1.from) and MapSet.member?(ids, &1.to)))
    registered!(part.steps)
  end

  def check!(:fallbacks, plugin) do
    group = %{key: "probe", name: "Probe"}

    fall =
      plugin.compile(group, %{again: "start", carry_on: "next", error_pipe: nil, name: "Probe"})

    assert is_binary(fall.entry)
    registered!(fall.steps)
  end

  def check!(:card_classes, plugin) do
    assert plugin.tone() in [:amber, :indigo, :rose, :grey], "a tone of the design"

    case plugin.confirm() do
      nil -> :ok
      confirm -> assert is_binary(confirm.title) and is_binary(confirm.ok)
    end

    for after_steps <- [[], [%{key: "http", effect: :outside}], [%{key: "x", effect: :permanent}]],
        type <- ["approval", "question"] do
      assert is_boolean(plugin.claims?(%{step: %{type: type}, type: nil, after: after_steps}))
    end
  end

  def check!(:connection_kinds, plugin) do
    assert is_boolean(plugin.sends?())

    with true <- plugin.sends?(),
         {:ok, settings} <- built_or_nil(plugin.settings()) do
      headers = plugin.headers(settings, "a-secret-for-the-contract")
      assert is_map(headers) and map_size(headers) > 0
      assert Enum.all?(headers, fn {name, value} -> is_binary(name) and is_binary(value) end)
    end
  end

  def check!(:trigger_types, plugin) do
    assert is_binary(plugin.icon()) and is_binary(plugin.source()) and is_binary(plugin.example())

    assert plugin.started_by() in [:person, :schedule, :event, :webhook, :chat, :signal, :source]

    settings = trigger_settings(plugin.settings())
    assert is_binary(plugin.title(settings))
    assert is_binary(plugin.code(settings, %{host: "site.test"}))

    if function_exported?(plugin, :next_at, 2) do
      now = DateTime.utc_now()

      case plugin.next_at(settings, now) do
        nil -> :ok
        %DateTime{} = at -> assert DateTime.compare(at, now) == :gt
      end
    end
  end

  def check!(:templates, plugin) do
    assert is_binary(plugin.group()) and is_binary(plugin.source()) and is_binary(plugin.icon())
    assert plugin.tint() in MishkaAutomation.Template.tints(), "a tint of the design"
    assert is_map(plugin.sample_input())
    Enum.each(plugin.needs(), &need!/1)

    {:ok, answers} = built_or_nil(plugin.settings())
    draft = plugin.draft(answers)

    assert {:ok, _definition} = MishkaAutomation.Workflow.Draft.definition(draft),
           "the draft of the default answers builds"

    registered!(for step <- draft["steps"], do: %{type: step["type"]})
  end

  defp need!(%{kind: :connection, name: name, help: help, connection_kind: kind}),
    do: assert(is_binary(name) and is_binary(help) and is_binary(kind))

  defp need!(%{kind: :extension, app: app, name: name, help: help}),
    do: assert(is_atom(app) and is_binary(name) and is_binary(help))

  defp need!(need), do: flunk("a need of a connection or an extension, not #{inspect(need)}")

  defp built_or_nil(nil), do: {:ok, nil}
  defp built_or_nil(module), do: module.builder(%{})

  defp trigger_settings(nil), do: %{}

  defp trigger_settings(module) do
    case module.builder(%{}) do
      {:ok, struct} -> struct |> Map.from_struct() |> Map.new(fn {k, v} -> {to_string(k), v} end)
      {:error, _needs_values} -> %{}
    end
  end

  defp registered!(steps) do
    for step <- steps,
        do: assert({:ok, _module} = StepTypes.fetch(step.type), "no step type #{step.type}")
  end

  @doc false
  # only this process's queries: other tests run beside it
  def queried(_event, _measurements, _metadata, parent) when parent == self(),
    do: send(parent, :queried)

  def queried(_event, _measurements, _metadata, _parent), do: :ok

  # a rule the gate asks under its row lock may not touch the database
  defp pure!(check) do
    handler = "plugin-case-#{inspect(self())}"
    parent = self()

    :telemetry.attach(
      handler,
      [:mishka_automation, :repo, :query],
      &__MODULE__.queried/4,
      parent
    )

    try do
      for _round <- 1..20, counts <- @counts, do: check.(counts)
    after
      :telemetry.detach(handler)
    end

    refute_received :queried, "a rule the gate asks under its row lock read the database"
  end
end
