# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Rules do
  @moduledoc """
  What the engine lets each level do, as the Trust page (#168) explains it in How levels work and
  Never allowed: each kind of step (`MishkaAutomation.Trust.Gate.kinds/0`) with what each level
  does with it (`MishkaAutomation.Trust.Gate.cells/1`, the rule the engine obeys) and the step
  types and tools of that kind; the risk classes (`MishkaAutomation.RiskClass`), which always
  need a person, at every level; and what a blocklist rule may name (`block_options/0`).

  The step types are the installed ones (`MishkaAutomation.Plugins.infos/1`), each in the kind
  its effect makes (`MishkaAutomation.Trust.Gate.kind/1`); the tools are the operations the
  extensions declare (`MishkaAutomation.Tools.all/0`): a read is `read`, a change `undo`, one that
  makes something public `permanent`. A step type or tool of a risk class is drawn with its class,
  not its kind.

  `kinds/0` and `risks/0` read nothing from the database, so the reading material is drawn at
  once; the numbers of this month come later, only when How levels work (or a drawer of it) is
  opened, from `month/2`.

  ## Queries

    * `month/2`: one aggregate read of this month's step runs the gate met (three counts by kind:
      all, asked a person, refused), the person's site, every site for a master on All sites
      (`MishkaAutomation.StepRun`'s `:every_site`), and one aggregate read of this month's cards
      by risk class (`MishkaAutomation.Wait`'s `:cards`). A failed read is answered as an error,
      never raised.
    * `last_hits/1`: the last three steps one rule refused, with their runs' numbers and
      workflows' names: one read with two loads, when its drawer opens.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{PlainWords, Plugins, StepRun, Tools, Wait}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Trust.When

  import MishkaAutomationWeb.Overview.Parts, only: [number: 1]

  @counts %{
    "read" => {:read_calls, :read_asked, :read_refused},
    "undo" => {:undo_calls, :undo_asked, :undo_refused},
    "outside" => {:outside_calls, :outside_asked, :outside_refused},
    "permanent" => {:permanent_calls, :permanent_asked, :permanent_refused}
  }

  @doc """
  Each kind of step as How levels work draws it: `key`, `name`, `eg`, `icon`, `tone`, `cells`
  (levels 1 to 4), `doc` and `steps` (the keys of its step types and tools). Reads nothing.
  """
  @spec kinds() :: [map()]
  def kinds do
    steps = steps_by_kind()

    for key <- Gate.kinds() do
      key
      |> words()
      |> Map.merge(%{key: key, cells: Gate.cells(key), steps: Map.get(steps, key, [])})
    end
  end

  @doc """
  The risk classes the installed plugins bring, in their order: `key`, `name` and `text` (what
  it covers). Reads nothing.
  """
  @spec risks() :: [map()]
  def risks do
    for class <- Plugins.infos(:risk_classes),
        do: %{key: class.key, name: class.label, text: class.summary}
  end

  @doc """
  This month's numbers of How levels work, for `user`, since `since`: `kinds`, each kind's calls
  in words ("3 calls this month, 1 asked a person first"), `numbers`, the same as `%{calls:,
  asked:, refused:}` for its bar, and `risks`, how many cards asked a person about a step of each
  risk class. Two queries; `{:error, error}` when one fails.
  """
  @spec month(map(), DateTime.t()) ::
          {:ok,
           %{
             kinds: %{String.t() => String.t()},
             numbers: %{String.t() => %{atom() => non_neg_integer()}},
             risks: %{String.t() => non_neg_integer()}
           }}
          | {:error, term()}
  def month(user, since) do
    with {:ok, counts} <- month_counts(user, since),
         {:ok, asked} <- asked(user, since, Enum.map(risks(), & &1.key)) do
      {:ok,
       %{
         kinds: Map.new(Gate.kinds(), &{&1, month_text(counts, &1)}),
         numbers: Map.new(Gate.kinds(), &{&1, month_numbers(counts, &1)}),
         risks: asked
       }}
    end
  end

  defp month_numbers(counts, kind) do
    {calls, asked, refused} = @counts[kind]
    %{calls: counts[calls] || 0, asked: counts[asked] || 0, refused: counts[refused] || 0}
  end

  @doc """
  What a blocklist rule may name, as its form offers it: every installed step type by its key and
  every tool by its name, `{label, value}`, the step types first: each label says it in words with the
  name a pattern is written with after it. A pattern can still be typed.
  """
  @spec block_options() :: [{String.t(), String.t()}]
  def block_options do
    types =
      for %{module: module} <- Plugins.infos(:step_types),
          values = Plugins.values(module),
          is_binary(values.key),
          do:
            {gettext("Step type: {$name} · {$key}",
               name: PlainWords.step_type(values.key),
               key: values.key
             ), values.key}

    tools =
      for tool <- Tools.all(),
          do:
            {gettext("Tool: {$name} · {$key}",
               name: Tools.readable(tool.name, tool.resource),
               key: tool.name
             ), tool.name}

    Enum.sort(types) ++ Enum.sort(tools)
  end

  defp asked(_user, _since, []), do: {:ok, %{}}

  defp asked(user, since, keys) do
    named = Enum.with_index(keys, fn key, index -> {Reads.key(:class, index), key} end)
    cards = Ash.Query.filter(Wait, kind == :decision and inserted_at >= ^since)

    aggregates =
      for {name, key} <- named,
          do: {name, :count, query: Ash.Query.filter(cards, risk_class == ^key)}

    Wait
    |> Ash.Query.for_read(:cards, %{}, actor: user, tenant: user.site_id)
    |> Ash.aggregate(aggregates, actor: user, tenant: user.site_id)
    |> case do
      {:ok, counts} -> {:ok, Map.new(named, fn {name, key} -> {key, counts[name] || 0} end)}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The last three steps the rule `%{site_id, pattern}` refused, the newest first, as its drawer
  lists them: `{title, note}`, the workflow and the step, then the run's number and when, in the
  site's time zone.
  """
  @spec last_hits(%{
          required(:site_id) => String.t(),
          required(:pattern) => String.t(),
          optional(atom()) => any()
        }) :: [{String.t(), String.t()}]
  def last_hits(%{site_id: site_id, pattern: pattern}) do
    StepRun
    |> Ash.Query.filter(level_gate == :blocked and blocked_by == ^pattern)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.select([:id, :site_id, :step_id, :type, :inserted_at, :run_id])
    |> Ash.Query.load([:step_name, run: [:number, workflow: [:name]]])
    |> Ash.Query.limit(3)
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, steps} -> Enum.map(steps, &hit/1)
      {:error, _error} -> []
    end
  end

  defp hit(step) do
    workflow = (step.run && step.run.workflow && step.run.workflow.name) || gettext("A workflow")

    {gettext("{$workflow} tried \"{$step}\" ({$type})",
       workflow: workflow,
       step: step.step_name || step.step_id,
       type: step.type
     ),
     gettext("run \#{$number} · {$day}",
       number: step.run && step.run.number,
       day: When.text(step.inserted_at, step.site_id)
     )}
  end

  defp month_counts(user, since) do
    aggregates =
      for {kind, {calls, asked, refused}} <- @counts,
          query = Ash.Query.filter(StepRun, risk_kind == ^kind),
          {name, query} <- [
            {calls, query},
            {asked, Ash.Query.filter(query, level_gate == :asked)},
            {refused, Ash.Query.filter(query, level_gate == :refused)}
          ],
          do: {name, :count, query: query}

    user
    |> counted(since)
    |> Ash.aggregate(aggregates, reader(user))
  end

  defp counted(%{site_id: nil} = user, since) do
    StepRun
    |> Ash.Query.for_read(:every_site, %{}, actor: user)
    |> Ash.Query.filter(inserted_at >= ^since and not is_nil(level_gate))
  end

  defp counted(_user, since),
    do: Ash.Query.filter(StepRun, inserted_at >= ^since and not is_nil(level_gate))

  defp reader(%{site_id: nil} = user), do: [actor: user]
  defp reader(user), do: [tenant: user.site_id, authorize?: false]

  defp month_text(counts, kind) do
    {calls, asked, refused} = @counts[kind]
    month_text(counts[calls] || 0, counts[asked] || 0, counts[refused] || 0)
  end

  defp month_text(0, _asked, _refused), do: gettext("No calls this month yet")

  defp month_text(calls, 0, 0),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call this month, none asked a person}}\n* {{{$n} calls this month, none asked a person}}",
        n: number(calls),
        count: calls
      )

  defp month_text(calls, 0, refused),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call this month, none asked a person, {$refused} refused}}\n* {{{$n} calls this month, none asked a person, {$refused} refused}}",
        n: number(calls),
        refused: number(refused),
        count: calls
      )

  defp month_text(calls, asked, 0),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call this month, {$asked} asked a person first}}\n* {{{$n} calls this month, {$asked} asked a person first}}",
        n: number(calls),
        asked: number(asked),
        count: calls
      )

  defp month_text(calls, asked, refused),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call this month, {$asked} asked a person first, {$refused} refused}}\n* {{{$n} calls this month, {$asked} asked a person first, {$refused} refused}}",
        n: number(calls),
        asked: number(asked),
        refused: number(refused),
        count: calls
      )

  # The step types and tools of each kind, those of a risk class left to their class.
  defp steps_by_kind do
    types =
      for %{module: module} <- Plugins.infos(:step_types),
          values = Plugins.values(module),
          facts = Gate.facts(nil, values),
          is_nil(facts.risk_class),
          kind = Gate.kind(facts),
          kind != nil,
          do: {kind, values.key}

    tools =
      for tool <- Tools.all(),
          is_nil(tool.risk_class),
          tool.risk in [:read, :change, :outside, :permanent],
          do: {tool |> Gate.of_tool() |> Gate.kind(), tool.name}

    Enum.group_by(types ++ tools, &elem(&1, 0), &elem(&1, 1))
  end

  defp words("read"),
    do: %{
      name: gettext("Read"),
      eg: gettext("search, fetch, list"),
      icon: "eye",
      tone: :ok,
      doc:
        gettext(
          "It only looks. Nothing on the site or outside changes, so a wrong read costs a little money and nothing else."
        )
    }

  defp words("undo"),
    do: %{
      name: gettext("Change it can undo"),
      eg: gettext("save a draft, add a tag"),
      icon: "edit",
      tone: :blue,
      doc:
        gettext(
          "It writes inside the CMS, and the old state is kept as a version. An undo brings it back."
        )
    }

  defp words("outside"),
    do: %{
      name: gettext("Outside action"),
      eg: gettext("send a message, open a pull request"),
      icon: "send",
      tone: :info,
      doc:
        gettext(
          "It leaves the site: a message, an email, a pull request. Other people see it, so it cannot be taken back quietly."
        )
    }

  defp words("permanent"),
    do: %{
      name: gettext("Permanent change"),
      eg: gettext("publish, merge, send money back"),
      icon: "warn",
      tone: :warn,
      doc:
        gettext(
          "It cannot be taken back, or undoing it is costly: a published post, a merged branch, a refund."
        )
    }
end
