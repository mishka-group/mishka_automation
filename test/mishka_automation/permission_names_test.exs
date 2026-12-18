# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PermissionNamesTest do
  @moduledoc """
  Every permission-looking string literal in `lib/` follows the CMS's grammar and is a name a site
  can grant, as the host's own check reads every extension (`mishka_cms`,
  `test/mishka_cms/permission_names_test.exs`): `*`, `admin:*`, or
  `admin:<dashboard|api>:<area>[:<sub>]`, with `*` only as the whole last segment. A name the code
  asks for is created by the core's install or by `MishkaAutomation.Provision`, and a list asks
  only for the leaf names it means. A prefix is written as `{:under, prefix}`, never as a piece a
  name is glued from. The hub's default rules name tools, not permissions
  (`MishkaAutomation.Hooks.HubDefaultRules`, `accounts:token:*` is every action of a resource), so
  their patterns are not read as permission names.
  """
  use ExUnit.Case, async: true

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @looking ~r/^(admin:[a-z0-9_:*]*|[a-z0-9_:]+:\*|page:code:write)$/
  @grammar ~r/^(\*|admin:\*|admin:(dashboard|api)(:[a-z][a-z0-9_]*)*(:\*)?)$/
  @prefixes ~w(admin:dashboard admin:api)
  @tool_patterns MapSet.new(MishkaAutomation.Hooks.HubDefaultRules.rules(), & &1.tool)

  test "every permission name in the code follows the grammar" do
    wrong =
      for {file, name} <- names(),
          not Regex.match?(@grammar, name),
          uniq: true,
          do: "#{file}: #{inspect(name)}"

    assert wrong == [], "not a permission name:\n" <> Enum.join(wrong, "\n")
  end

  test "every permission name the code asks for is created by the install" do
    listed =
      Enum.map(
        MishkaCmsCore.Install.Bootstrap.permissions() ++ MishkaAutomation.Provision.permissions(),
        &elem(&1, 0)
      )

    missing =
      for {file, name} <- names(),
          Regex.match?(@grammar, name),
          name not in listed,
          name not in @prefixes,
          uniq: true,
          do: "#{file}: #{inspect(name)}"

    assert missing == [], "not created by the install:\n" <> Enum.join(missing, "\n")
  end

  test "no list asks for a wildcard beside a name it covers" do
    redundant =
      for file <- files(),
          Path.extname(file) != ".heex",
          list <- lists(File.read!(file)),
          wide <- list,
          narrow <- list,
          wide != narrow and AccessPermissions.covers?(wide, narrow),
          uniq: true,
          do: "#{file}: #{inspect(wide)} beside #{inspect(narrow)}"

    assert redundant == [], "a wildcard beside a name it covers:\n" <> Enum.join(redundant, "\n")
  end

  defp files, do: Path.wildcard("lib/**/*.{ex,exs,heex}")

  defp names do
    for file <- files(),
        name <- literals(Path.extname(file), File.read!(file)),
        looking?(name),
        not MapSet.member?(@tool_patterns, name),
        do: {file, name}
  end

  defp looking?(text), do: Regex.match?(@looking, text)

  defp lists(source) do
    {_ast, found} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:sigil_w, _meta, [{:<<>>, _, [words]}, _mods]} = node, found when is_binary(words) ->
          {node, [Enum.filter(String.split(words), &looking?/1) | found]}

        list, found when is_list(list) ->
          {list, [Enum.filter(list, &(is_binary(&1) and looking?(&1))) | found]}

        node, found ->
          {node, found}
      end)

    found
  end

  defp literals(".heex", source),
    do: ~r/"([^"\s]*)"/ |> Regex.scan(source, capture: :all_but_first) |> List.flatten()

  defp literals(_elixir, source) do
    {_ast, found} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:sigil_w, _meta, [{:<<>>, _, [words]}, _mods]}, found when is_binary(words) ->
          {nil, String.split(words) ++ found}

        {:sigil_H, _meta, [{:<<>>, _, [template]}, _mods]}, found when is_binary(template) ->
          {nil, literals(".heex", template) ++ found}

        {:under, prefix}, found when is_binary(prefix) ->
          {nil, found}

        text, found when is_binary(text) ->
          {text, [text | found]}

        node, found ->
          {node, found}
      end)

    found
  end
end
