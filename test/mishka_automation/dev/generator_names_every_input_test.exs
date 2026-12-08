# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.GeneratorNamesEveryInputTest do
  @moduledoc """
  Every generator in `MishkaAutomation.Dev.Generator` names every input its action takes, and its
  master twin's, as `MishkaCmsCore.Dev.GeneratorNamesEveryAttributeTest` holds the core's.

  An input a generator says nothing about is invented by `Ash.Generator` from its type, which is
  looser than the resource: a boolean becomes a coin flip and a map a random one, so a seed is
  wrong now and then and nothing says why. Read from the source, not sampled: what is certain is
  the list of names, so a new attribute or argument on an action fails here, naming the
  generator, instead of surfacing as a flaky seed.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{Run, RunEvent, StepRun, Wait}

  defp generators do
    source = :compile |> Generator.module_info() |> Keyword.fetch!(:source) |> to_string()
    {:ok, ast} = source |> File.read!() |> Code.string_to_quoted()

    {_ast, {_current, found}} =
      Macro.prewalk(ast, {nil, []}, fn
        {:def, _, [{name, _, args} | _]} = node, {_current, found} when is_atom(name) ->
          {node, {"#{name}/#{length(args || [])}", found}}

        {:changeset_generator, _,
         [_subject, {:twin, _, [resource, action, _]}, {:options, _, [_ | rest]}]} =
            node,
        {current, found} ->
          defaults = hd(rest)

          {node, {current, [{current, resource(resource), action, defaults} | found]}}

        {:changeset_generator, _, _args} = node, {current, found} ->
          {node, {current, [{current, :unread, nil, nil} | found]}}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(found)
  end

  # The generator's aliases are all of `MishkaAutomation`'s resources.
  defp resource({:__aliases__, _meta, parts}), do: Module.concat([MishkaAutomation | parts])

  # The action and its master twin, when the resource has one.
  defp twins(resource, name) do
    master = "master_#{name}"

    for action <- Ash.Resource.Info.actions(resource),
        action.name == name or Atom.to_string(action.name) == master,
        do: action
  end

  defp inputs(action),
    do: action.accept ++ for(argument <- action.arguments, argument.public?, do: argument.name)

  test "every changeset generator in the module is read" do
    found = generators()
    unread = for {fun, :unread, _action, _defaults} <- found, do: fun

    assert unread == [],
           "write these as changeset_generator(subject, twin(...), options(...)): #{inspect(unread)}"

    assert length(found) >= 25,
           "the source walk found only #{inspect(Enum.map(found, &elem(&1, 0)))}"
  end

  test "no generator leaves an input of its action or its master twin for Ash to invent" do
    unnamed =
      for {fun, resource, action, defaults} <- generators(),
          resource != :unread,
          twin <- twins(resource, action),
          input <- inputs(twin) -- Keyword.keys(defaults),
          do: "#{fun} → #{inspect(resource)}.#{twin.name} #{input}"

    assert unnamed == [],
           "these are invented at random on every call — name each one:\n" <>
             Enum.join(unnamed, "\n")
  end

  test "a copy of the engine's history carries what it is given and invents nothing" do
    for {generator, record} <- [
          {&Generator.past_run/2, %Run{}},
          {&Generator.past_step_run/2, %StepRun{}},
          {&Generator.past_event/2, %RunEvent{}},
          {&Generator.past_card/2, %Wait{}}
        ] do
      site_id = Ecto.UUID.generate()
      drawn = record |> generator.(site_id: site_id) |> Enum.at(0)
      resource = record.__struct__
      given = %{record | site_id: site_id}

      changed =
        for name <- Ash.Resource.Info.attribute_names(resource),
            Map.get(drawn, name) != Map.get(given, name),
            do: name

      assert changed == [], "#{inspect(resource)} invented #{inspect(changed)}"
      assert drawn.site_id == site_id
    end
  end
end
