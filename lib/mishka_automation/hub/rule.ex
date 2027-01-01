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
      `"outside:crm:*"`), `"*"` for every tool, or a name with `*` for one whole word of it
      (`"*:order:refund"` covers `"shop:order:refund"` and `"pay:order:refund"`, not
      `"shop:order:refund_all"`), so a rule can name an action of every extension;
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
    * `when`: the input the rule is about, nil for every call: a map of an input's name to the
      values it holds for (`%{"status" => ["published", "scheduled"]}`), compared as text
      whatever the client sent. It holds only for a call whose input names one of those values
      (`MishkaAutomation.Hub.Rules.with_input/3`); for a list or a card, where there is no input,
      it does not hold, so the tool stays offered and a call that matches still asks;
    * `on`: only of a tool's own rule (its `rule_on`), never of one that is kept or that a plugin of
      `"hub:rules"` hands over: the values the record a call changes has now, as `when` has them for
      the input (`MishkaAutomation.Hub.Rules.OnRecord`). A list or a card has no record, so it does
      not hold there either;
    * `scope`: where it holds: `site_id` (nil is every site), `group` (an MCP's key), `client_id`
      (one access key or sign-in), `who` (`:any`, `:staff`, `:site_user`, or `:anyone`: only a
      stranger on an open MCP, nobody signed in; `:any` and `:site_user` cover them too) and `via` (`:any`,
      `:outside` for an agent, `:workflow` for a workflow's tool step); no scope is everywhere;
    * `source`: who said it, set by the hub when it reads the rule, never by whoever declares it:
      `:ash` (an action's own, `MishkaAutomation.Hub.AgentRules`), `:hub` (the hub's own: a caller
      who is not staff), `:outside` (a run read words from outside, `MishkaAutomation.Guard.Floor`), `:master` (All sites), `:site`, `:mcp`, `:key`, `:plugin`
      (`"hub:rules"`), and in a verdict `:policy` (the site's Runs alone / Asks first / Never) or
      `:default` (the tool's own default).
  """

  use GuardedStruct

  alias MishkaAutomation.Hub.Rules.Names

  @caps [:alone, :ask, :read_only, :person, :never]
  @risks [:read, :change, :outside, :permanent, :person]
  @tool ~r/^(\*|([a-z0-9_]+|\*)([:.]([a-z0-9_]+|\*))*)$/

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :risks_known} do
    field :id, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=40])"
    field :tool, String.t(), enforce: true, validator: {__MODULE__, :tool_shape}
    field :risks, list(atom()), default: [], derives: "validate(list)"

    field :cap, atom(),
      enforce: true,
      derives: "validate(enum=Atom[alone::ask::read_only::person::never])"

    field :line, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=300])"
    field :when, map(), validator: {__MODULE__, :when_shape}
    field :on, map(), validator: {__MODULE__, :never_declared}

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

  # How strict each cap is on a tool that reads and on any other: a Read only leaves the first alone.
  @holds %{"never" => {3, 3}, "person" => {2, 2}, "ask" => {1, 1}, "read_only" => {0, 3}}

  @doc """
  Whether a rule changed from the cap `from` to `to` gives an agent more freedom with some tool;
  each an atom or its word.

      iex> MishkaAutomation.Hub.Rule.looser?(:read_only, :person)
      true
      iex> MishkaAutomation.Hub.Rule.looser?("ask", "never")
      false
  """
  @spec looser?(atom() | String.t(), atom() | String.t()) :: boolean()
  def looser?(from, to) do
    {reads, others} = Map.fetch!(@holds, to_string(from))
    {reads_now, others_now} = Map.fetch!(@holds, to_string(to))
    reads_now < reads or others_now < others
  end

  @doc "Every cap, the loosest first; `:alone` is only a verdict's."
  @spec caps() :: [atom()]
  def caps, do: @caps

  @doc "The risks a rule may name, as the Library says them (`MishkaAutomation.Tools`)."
  @spec risks() :: [atom()]
  def risks, do: @risks

  @doc """
  `text` as a rule's pattern when it is one: a `tool` with a `*` in it (`"blog:*"`,
  `"*:*:refund"`), trimmed and lowercased, as a person types it in a picker. `{:ok, pattern}` or
  `:error` for a plain name or text that is no tool. No query.
  """
  @spec pattern(String.t()) :: {:ok, String.t()} | :error
  def pattern(text) when is_binary(text) do
    with true <- String.contains?(text, "*"),
         {:ok, :tool, pattern} <- tool_shape(:tool, text) do
      {:ok, pattern}
    else
      _plain_or_invalid -> :error
    end
  end

  @doc """
  Whether the pattern or name `tool` covers the tool `name`, whatever its risk: `covers?/3`
  for a rule with no risks. No query.
  """
  @spec names?(String.t(), String.t()) :: boolean()
  def names?(tool, name) when is_binary(tool) and is_binary(name), do: named?(tool, name)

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
  def when_shape(:when, nil), do: {:ok, :when, nil}

  def when_shape(:when, %{} = wanted) when map_size(wanted) in 1..20 do
    case Enum.all?(wanted, &condition?/1) do
      true ->
        {:ok, :when, Map.new(wanted, fn {key, values} -> {to_string(key), texts(values)} end)}

      false ->
        {:error, :when, "Each input of when names its values, at most 20 of them."}
    end
  end

  def when_shape(:when, _wanted),
    do: {:error, :when, "Each input of when names its values, at most 20 of them."}

  # Only the hub sets it, from what the tool's extension declared.
  @doc false
  def never_declared(:on, nil), do: {:ok, :on, nil}

  def never_declared(:on, _values),
    do: {:error, :on, "Only a tool's own rule is about its record."}

  defp condition?({key, values}) when (is_atom(key) or is_binary(key)) and is_list(values),
    do:
      length(values) in 1..20 and
        Enum.all?(values, &(is_atom(&1) or is_binary(&1) or is_number(&1)))

  defp condition?({key, value}) when is_atom(key) or is_binary(key),
    do: is_atom(value) or is_binary(value) or is_number(value)

  defp condition?(_entry), do: false

  defp texts(values), do: values |> List.wrap() |> Enum.map(&to_string/1)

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
  Whether `rule` covers the tool `name` (a name, by its pattern) of risk `risk`, by that name or by
  another one of the same act (`MishkaAutomation.Hub.Rules.Names`). No query.
  """
  @spec covers?(t(), String.t(), atom()) :: boolean()
  def covers?(%__MODULE__{tool: tool, risks: risks}, name, risk),
    do:
      (risks == [] or risk in risks) and
        name |> Names.of() |> Enum.any?(&named?(tool, &1))

  defp named?("*", _name), do: true

  defp named?(pattern, name) do
    case String.contains?(pattern, "*") do
      true -> words(String.split(pattern, [":", "."]), String.split(name, [":", "."]))
      false -> pattern == name
    end
  end

  # A `*` covers one word, and the rest of the name when it is the last word of the pattern.
  defp words(["*"], [_ | _]), do: true
  defp words(["*" | pattern], [_ | name]), do: words(pattern, name)
  defp words([word | pattern], [word | name]), do: words(pattern, name)
  defp words([], []), do: true
  defp words(_pattern, _name), do: false

  @doc """
  Whether `rule` holds for a call whose input is `input` (`when`, see the moduledoc): always for
  a rule with no `when`; for one with it, when some input it names holds one of its values,
  compared as text. A list of values in the input holds when one of them does. No query.
  """
  @spec holds_for?(t(), map() | nil) :: boolean()
  def holds_for?(%__MODULE__{when: nil}, _input), do: true

  def holds_for?(%__MODULE__{when: wanted}, %{} = input) do
    given = Map.new(input, fn {key, value} -> {to_string(key), value} end)

    Enum.any?(wanted, fn {key, values} ->
      given |> Map.get(key) |> List.wrap() |> Enum.any?(&(text(&1) in values))
    end)
  end

  def holds_for?(%__MODULE__{}, _input), do: false

  defp text(value) when is_binary(value), do: value
  defp text(%Ash.CiString{} = value), do: Ash.CiString.value(value)
  defp text(value) when is_atom(value) or is_number(value), do: to_string(value)
  defp text(_value), do: nil

  @doc """
  Whether a tool's own `rule` holds for a record whose attributes are `now` (their names and values):
  by its `on`, or by its `when` for a declaration that names no `on` yet. No query.
  """
  @spec holds_on?(t(), map()) :: boolean()
  def holds_on?(%__MODULE__{} = rule, now), do: holds_for?(%{rule | when: about(rule)}, now)

  @doc "The values of a record a tool's own `rule` is about: its `on`, or its `when`, or nil."
  @spec about(t()) :: map() | nil
  def about(%__MODULE__{on: nil, when: wanted}), do: wanted
  def about(%__MODULE__{on: on}), do: on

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
      "when" => rule.when,
      "scope" => scope
    }
  end

  defp plain(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp plain(value), do: value
end
