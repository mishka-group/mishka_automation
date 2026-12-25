# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.PluginCase do
  @moduledoc """
  The contract of a group rule plugin (`MishkaAutomation.Plugins`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.MajorityTest do
        use MishkaAutomation.Test.PluginCase, kind: :join_rules, module: MyExtension.JoinRule.Majority
      end

  Every kind is a guarded_struct contract (`GuardedStruct.Contract`), so a module's key, label,
  summary, settings and the data fields of its kind are checked when it compiles. This case reads
  its `info/0` and checks that its settings module builds, then the behaviour of its code
  callbacks by kind:

    * `:join_rules`: `met?/2` and `lost?/2` (when given) answer a boolean and `unmet/2` (when
      given) `:succeeded` or `:failed`, for a spread of counts, a thousand times with no database query, since the gate
      asks it under its row lock.
    * `:failure_rules`: `on_failed/2` answers `:close` or `:open` the same way.
    * `:group_modes`: `compile/3` of a group of two steps answers a part whose entry and exit are
      among its steps, every edge joins two of its steps, and every step it makes has a
      registered step type.
    * `:fallbacks`: `compile/2` answers an entry, and every step it makes has a registered step
      type.
    * `:step_families`: `member?/1` answers a boolean for every registered step type, and each
      step type of `steps:` is claimed by this family (`MishkaAutomation.StepFamily.claim/2`)
      and names no family that is not registered:

          use MishkaAutomation.Test.PluginCase,
            kind: :step_families,
            module: MyExtension.StepFamily.Seo,
            steps: [MyExtension.StepType.Outline]
    * `:pipe_kinds`: `offered?/2` answers a boolean and `badge/2` text or nil for a pipe forwards
      and back, with and without outcomes; where it is offered, `apply/3` answers `{:ok, fields}`
      or `{:error, sentence}`, and `outcomes/1` (when given) is text.
    * `:pipe_colours`: its tone is a name the canvas takes (at most 40 letters, digits and
      underscores) and has a name a page shows.
    * `:card_classes`: `claims?/1` answers a boolean for an approval and a question before steps of
      each effect, with no database query.
    * `:connection_kinds`: a kind that sends defines `attach/3`, which answers a `Req.Request` that
      reaches the server with more than the unsigned one, from its settings as they build with
      nothing typed (when they do) and a secret.
    * `:trigger_types`: `title/1` and `code/2` answer text for its settings built from nothing (or
      for none), `next_at/2`, when given, answers a later time or nil, and `gives/0`, when given,
      a name and a line of help for each value.
    * `:coding_agents`: `connect/1` answers the lines that add the hub to it, one of them with its address.
    * `:coding_boxes`: it says what a site lacks while no runner has it, as a sentence.
    * `:theme_parts`: the resource has every field the part names, none of them a secret or an id;
      each link names its own field and a registered part; the actions the export, the write and the
      undo call are there.
    * `:templates`: every question has a default, and the draft of the default answers builds
      (`MishkaAutomation.Workflow.Draft.definition/1`) with no problem, every step of a
      registered step type.
  """

  use ExUnit.CaseTemplate

  using opts do
    kind = Keyword.fetch!(opts, :kind)
    module = Keyword.fetch!(opts, :module)
    steps = Keyword.get(opts, :steps, [])

    quote do
      @plugin unquote(module)
      @kind unquote(kind)
      @steps unquote(steps)

      test "#{inspect(@plugin)} names itself as a #{@kind} plugin" do
        unquote(__MODULE__).check_names!(@plugin)
      end

      test "#{inspect(@plugin)} keeps the #{@kind} contract" do
        unquote(__MODULE__).check!(@kind, @plugin)
      end

      if @steps != [] do
        test "#{inspect(@plugin)} holds its step types" do
          unquote(__MODULE__).check_steps!(@plugin, @steps)
        end
      end
    end
  end

  import ExUnit.Assertions

  alias Ash.Resource.Info
  alias MishkaAutomation.{Plugins, StepFamily}

  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.WaitReason.Said
  alias MishkaAutomation.Workflow.GroupRules

  @doc false
  def check_names!(plugin) do
    info = plugin.info()

    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
    settings!(info.settings)
  end

  defp settings!(nil), do: :ok

  defp settings!(module),
    do: assert(Code.ensure_loaded?(module) and function_exported?(module, :builder, 1))

  @counts for total <- [1, 3, 5],
              ok <- 0..total,
              refused <- 0..ok,
              failed <- 0..(total - ok),
              do: %{
                total: total,
                needed: max(div(total, 2), 1),
                ok: ok,
                refused: refused,
                failed: failed,
                open: total - ok - failed
              }

  @doc false
  def check!(:join_rules, plugin) do
    pure!(fn counts ->
      assert is_boolean(plugin.met?(counts, %{}))

      if function_exported?(plugin, :unmet, 2),
        do: assert(plugin.unmet(counts, %{}) in [:succeeded, :failed])

      if function_exported?(plugin, :lost?, 2),
        do: assert(is_boolean(plugin.lost?(counts, %{})))
    end)
  end

  def check!(:failure_rules, plugin) do
    pure!(fn counts -> assert plugin.on_failed(counts, %{}) in [:close, :open] end)
  end

  def check!(:group_modes, plugin) do
    group = %{
      key: "probe",
      name: "Probe",
      mode: Plugins.key(plugin),
      rules: %{items: "input.items"}
    }

    members =
      for id <- ["one", "two"],
          do: %{id: id, type: "condition", name: id, group: "probe", settings: %{"rules" => []}}

    rules = GroupRules.resolve(group, %{}, Defaults.get())
    part = plugin.compile(group, members, %{rules: rules})
    ids = MapSet.new(part.steps, & &1.id)

    assert MapSet.member?(ids, part.entry) and MapSet.member?(ids, part.exit)
    assert Enum.all?(part.edges, &(MapSet.member?(ids, &1.from) and MapSet.member?(ids, &1.to)))

    if function_exported?(plugin, :hands_on, 0),
      do: assert(<<_word, _::binary>> = plugin.hands_on())

    registered!(part.steps)
  end

  def check!(:fallbacks, plugin) do
    group = %{key: "probe", name: "Probe"}

    fall =
      plugin.compile(group, %{again: "start", carry_on: "next", error_pipe: nil, name: "Probe"})

    assert is_binary(fall.entry)
    registered!(fall.steps)
  end

  def check!(:step_families, plugin) do
    for module <- Plugins.all(:step_types),
        do: assert(is_boolean(plugin.member?(module.info())))
  end

  def check!(:pipe_kinds, plugin) do
    for back? <- [false, true],
        outcomes <- [[], ["ok", "error"]],
        pipe <- [%{}, %{"on" => "ok", "condition" => nil, "max_visits" => 3}] do
      ctx = %{back?: back?, outcomes: outcomes, failures: ["error"], labels: %{}, step_ids: []}

      assert is_boolean(plugin.offered?(pipe, ctx))
      badge!(plugin.badge(pipe, ctx))

      if plugin.offered?(pipe, ctx) do
        assert {result, _detail} = plugin.apply(pipe, %{}, ctx)
        assert result in [:ok, :error]
      end

      if function_exported?(plugin, :outcomes, 1),
        do: assert(Enum.all?(plugin.outcomes(ctx), &is_binary/1))
    end
  end

  def check!(:pipe_colours, plugin) do
    tone = MishkaAutomation.PipeColour.tone(plugin)
    assert Regex.match?(~r/^[a-z][a-z0-9_]{0,39}$/, tone)
    assert is_boolean(plugin.info().pickable)
    assert is_binary(MishkaAutomation.PipeColour.name(tone))
  end

  def check!(:card_classes, plugin) do
    for after_steps <- [[], [%{key: "http", effect: :outside}], [%{key: "x", effect: :permanent}]],
        type <- ["approval", "question"] do
      assert is_boolean(plugin.claims?(%{step: %{type: type}, type: nil, after: after_steps}))
    end
  end

  def check!(:connection_kinds, plugin) do
    values = Plugins.values(plugin)

    with true <- values.sends?,
         {:ok, settings} <- built_or_nil(values.settings) do
      assert function_exported?(plugin, :attach, 3), "a kind that sends defines attach/3"

      req = Req.new(url: "https://plugin-case.test/", method: :post, body: "{}", retry: false)
      signed = plugin.attach(req, settings, "a-secret-for-the-contract")

      assert %Req.Request{} = signed, "attach/3 answers a Req request"

      assert received_headers(signed) != received_headers(req),
             "the signed request reaches the server with what the kind adds"
    end
  end

  def check!(:trigger_types, plugin) do
    settings = trigger_settings(plugin.info().settings)
    assert is_binary(plugin.title(settings))
    assert is_binary(plugin.code(settings, %{host: "site.test"}))

    if function_exported?(plugin, :next_at, 2) do
      now = DateTime.utc_now()

      case plugin.next_at(settings, now) do
        nil -> :ok
        %DateTime{} = at -> assert DateTime.compare(at, now) == :gt
      end
    end

    if function_exported?(plugin, :gives, 0) do
      for given <- plugin.gives() do
        assert %{name: <<_name, _rest::binary>>, doc: <<_help, _more::binary>>} = given
      end
    end
  end

  def check!(:coding_agents, plugin) do
    setup = %{name: "probe", address: "https://site.test/mcp/dev", way: :browser}

    assert [_one | _more] = lines = plugin.connect(setup)
    assert Enum.any?(lines, &(&1.text =~ setup.address)), "no line names the address of the hub"
  end

  def check!(:coding_boxes, plugin), do: assert(plugin.needs() =~ ~r/\w\.$/)

  # Its words may read who made it so: it is asked inside the suite's sandbox.
  def check!(:wait_reasons, plugin) do
    MishkaAutomation.Test.Case.setup_sandbox(%{async: true})

    for step <- [
          %{"type" => "flow.log", "settings" => %{}},
          %{"type" => "cms.tool_call", "settings" => %{"tool" => "nobody:thing:do"}}
        ],
        do: assert(Enum.all?(plugin.needs(step), &is_binary/1))

    asker = %{site_id: Ash.UUID.generate(), viewer: nil}
    names = ["nobody:thing:do"]
    missing = plugin.missing(names, asker.site_id)
    assert plugin.missing([], asker.site_id) == %{}
    assert Map.keys(missing) -- names == [], "missing/2 answers only names it was asked about"

    for {name, state} <- missing do
      assert <<_first, _rest::binary>> = short = plugin.short(name, state)
      refute String.ends_with?(short, "."), "short/2 is a part of a sentence"
    end

    said = plugin.said(Map.to_list(missing), asker)
    assert length(said) == map_size(missing), "said/2 answers one map for each"
    for told <- said, do: assert({:ok, _said} = Said.builder(told))
  end

  def check!(:theme_parts, plugin) do
    part = plugin.info()

    for name <- part.identity ++ part.unique,
        do: assert(name in part.fields, "#{name} names a row, so it travels: add it to fields")

    for name <- part.fields do
      assert %{sensitive?: false, type: type} = Info.attribute(part.resource, name),
             "#{name} is no field of the resource, or a secret"

      assert type not in [Ash.Type.UUID, Ash.Type.UUIDv7], "#{name} is an id: name it as a link"
    end

    keys = for module <- [plugin | Plugins.all(:theme_parts)], do: Plugins.key(module)

    for %{field: field, as: as, part: key} <- part.links do
      assert Info.attribute(part.resource, field) && is_binary(as)
      assert key in keys, "no registered part #{key}"
    end

    for action <- [:read | theme_writes(part)],
        do: assert(Info.action(part.resource, action), "the resource has no action #{action}")
  end

  def check!(:templates, plugin) do
    {:ok, answers} = built_or_nil(plugin.info().settings)
    draft = plugin.draft(answers)

    assert {:ok, _definition} = MishkaAutomation.Workflow.Draft.definition(draft),
           "the draft of the default answers builds"

    registered!(for step <- draft["steps"], do: %{type: step["type"]})
  end

  defp theme_writes(%{actions: :master}), do: [:master_create, :master_update, :master_destroy]
  defp theme_writes(%{undo: :version}), do: [:create, :update, :destroy, :restore_version_api]
  defp theme_writes(_part), do: [:create, :update, :destroy]

  @doc false
  def check_steps!(plugin, steps) do
    families = Plugins.all(:step_families)

    assert plugin in families,
           "#{inspect(plugin)} is not registered on \"#{Plugins.event(:step_families)}\""

    for step <- steps, info = step.info() do
      assert StepFamily.unregistered(info, families) == nil,
             StepFamily.unregistered_text(info.key, info.family)

      assert StepFamily.claim(info, families) == plugin,
             "#{inspect(plugin)} does not hold the step type #{info.key}"
    end
  end

  defp badge!(nil), do: :ok
  defp badge!(badge), do: assert(is_binary(badge), "a badge is text or nil")

  defp received_headers(req) do
    echo = fn conn -> Req.Test.json(conn, Map.new(conn.req_headers)) end
    Req.request!(req, plug: echo).body
  end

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
        do:
          assert(
            {:ok, _module} = Plugins.fetch(:step_types, step.type),
            "no step type #{step.type}"
          )
  end

  # a rule the gate asks under its row lock may not touch the database
  defp pure!(check) do
    {_checked, queries} =
      MishkaAutomation.Test.Case.queries(fn ->
        for _round <- 1..20, counts <- @counts, do: check.(counts)
      end)

    assert queries == [], "a rule the gate asks under its row lock read the database"
  end
end
