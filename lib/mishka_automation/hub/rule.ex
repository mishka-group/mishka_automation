# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rule do
  @moduledoc """
  One rule of the MCP hub (#193, ADR 0023): what an agent may not do with some tools, said by a
  plugin, an admin, an MCP, a key or an Ash action, all in this one shape. A rule only ever takes
  away: there is no value that allows, and the strictest of every rule that matches holds
  (`MishkaAutomation.Hub.Rules.verdict/3`).

      %{tool: "shop:*", risks: [:permanent], cap: :ask}
      %{tool: "shop:order:refund", cap: :person, line: "Refund an order"}
      %{tool: "*", cap: :read_only, scope: %{who: :site_user}}
      %{tool: "shop:price:update", cap: :never, scope: %{via: :outside}}

    * `id`: a kept rule's id (a site's, All sites', an MCP's or a key's), so it can be taken away;
      nil for one in code;
    * `tool`: a tool's name (`"runs.start"`), a prefix ending in `*` (`"blog:*"`,
      `"outside:crm:*"`), or `"*"` for every tool;
    * `risks`: only the tools of these risks (`:read`, `:change`, `:outside`, `:permanent`,
      `:person`); `[]` is every risk, so "every permanent change asks first" is one rule;
    * `cap`, for each tool it covers:
      * `:ask`: offered, and a call asks a person first;
      * `:read_only`: a tool that only reads is untouched, any other is `:never` here;
      * `:person`: neither offered nor callable; the hub card lists it under "Only a person" with
        its `line`, and a call of it by a caller that could use it otherwise answers that line;
      * `:never`: neither offered nor callable, and not on the card;
      * `:alone` is never a rule's: it is only the answer of `Rules.verdict/3` when nothing capped
        a tool, and a map that says it is dropped (`MishkaAutomation.Hub.Rules.built/2`);
    * `line`: the sentence a person reads (the reason, the line under "Only a person"): a
      `gettext_noop/1` msgid for a rule in code, the admin's own words for one made on a page;
    * `scope`: where it holds: `site_id` (nil is every site), `group` (an MCP's key), `client_id`
      (one access key or sign-in), `who` (`:any`, `:staff`, `:site_user`, or `:anyone`: only a
      stranger on an open MCP, nobody signed in; `:any` and `:site_user` cover them too) and `via` (`:any`,
      `:outside` for an agent, `:workflow` for a workflow's tool step); no scope is everywhere;
    * `source`: who said it, set by the hub when it reads the rule, never by whoever declares it:
      `:ash` (an action's own, `MishkaAutomation.Hub.AgentRules`), `:hub` (the hub's own: a caller
      who is not staff), `:master` (All sites), `:site`, `:mcp`, `:key`, `:plugin`
      (`"hub:rules"`), and in a verdict `:policy` (the site's Runs alone / Asks first / Never) or
      `:default` (the tool's own default).
  """

  use GuardedStruct

  @caps [:alone, :ask, :read_only, :person, :never]
  @risks [:read, :change, :outside, :permanent, :person]
  @tool ~r/^(\*|[a-z0-9_]+([:.][a-z0-9_]+)*([:.]\*)?)$/

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :risks_known} do
    field :id, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=40])"
    field :tool, String.t(), enforce: true, validator: {__MODULE__, :tool_shape}
    field :risks, list(atom()), default: [], derives: "validate(list)"

    field :cap, atom(),
      enforce: true,
      derives: "validate(enum=Atom[alone::ask::read_only::person::never])"

    field :line, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=300])"

    sub_field :scope, struct(), authorized_fields: true do
      field :site_id, String.t(), derives: "validate(optional=[string, uuid])"

      field :group, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[string, max_len=40])"

      field :client_id, String.t(), derives: "validate(optional=[string, uuid])"

      field :who, atom(),
        default: :any,
        derives: "validate(enum=Atom[any::staff::site_user::anyone])"

      field :via, atom(), default: :any, derives: "validate(enum=Atom[any::outside::workflow])"
    end

    field :source, any()
  end

  @doc "Every cap, the loosest first; `:alone` is only a verdict's."
  @spec caps() :: [atom()]
  def caps, do: @caps

  @doc "The risks a rule may name, as the Library says them (`MishkaAutomation.Tools`)."
  @spec risks() :: [atom()]
  def risks, do: @risks

  @doc false
  def tool_shape(:tool, tool) when is_binary(tool) do
    trimmed = tool |> String.trim() |> String.downcase()

    case byte_size(trimmed) <= 160 and Regex.match?(@tool, trimmed) do
      true -> {:ok, :tool, trimmed}
      false -> {:error, :tool, "A tool's name, a prefix ending in *, or *."}
    end
  end

  def tool_shape(:tool, _tool), do: {:error, :tool, "A tool's name, a prefix ending in *, or *."}

  @doc false
  def risks_known(%{risks: risks} = attrs) when is_list(risks) do
    known = Enum.map(risks, &risk/1)

    case Enum.all?(known, &(&1 in @risks)) do
      true ->
        {:ok, %{attrs | risks: known}}

      false ->
        {:error, %{field: :risks, action: :main_validator, message: "A risk the Library knows."}}
    end
  end

  def risks_known(attrs), do: {:ok, attrs}

  defp risk(risk) when is_atom(risk), do: risk
  defp risk(risk) when is_binary(risk), do: Enum.find(@risks, risk, &(Atom.to_string(&1) == risk))
  defp risk(other), do: other

  @doc """
  Whether `rule` covers the tool `name` (a name, by its pattern) of risk `risk`. No query.
  """
  @spec covers?(t(), String.t(), atom()) :: boolean()
  def covers?(%__MODULE__{tool: tool, risks: risks}, name, risk),
    do: named?(tool, name) and (risks == [] or risk in risks)

  defp named?("*", _name), do: true

  defp named?(pattern, name) do
    case String.ends_with?(pattern, "*") do
      true -> String.starts_with?(name, String.trim_trailing(pattern, "*"))
      false -> pattern == name
    end
  end

  @doc "The map a rule is kept as in a setting or on a row: string keys, plain values."
  @spec kept(t()) :: map()
  def kept(%__MODULE__{} = rule) do
    scope =
      case rule.scope do
        nil ->
          nil

        scope ->
          scope
          |> Map.from_struct()
          |> Map.new(fn {key, value} -> {to_string(key), plain(value)} end)
      end

    %{
      "id" => rule.id,
      "tool" => rule.tool,
      "risks" => Enum.map(rule.risks, &Atom.to_string/1),
      "cap" => Atom.to_string(rule.cap),
      "line" => rule.line,
      "scope" => scope
    }
  end

  defp plain(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp plain(value), do: value
end
