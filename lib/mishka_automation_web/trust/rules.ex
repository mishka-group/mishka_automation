# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Rules do
  @moduledoc """
  What the engine lets each level do, as Trust and budgets (#37) draws it in "What runs alone,
  and what waits" (#121): each kind of step (`MishkaAutomation.Trust.Gate.kinds/0`) with what
  each level does with it (`MishkaAutomation.Trust.Gate.cells/1`, the rule the engine obeys), the
  step types and tools of that kind, and how the engine's gate met its steps this month; and
  the risk classes (`MishkaAutomation.RiskClass`), which wait for a person at every level, each
  with how many cards asked about a step of it this month; and the site's blocklist
  (`MishkaAutomation.BlockRule`), each rule with its refusals this month and the last ones.

  The step types are the installed ones (`MishkaAutomation.Plugins.infos/1`), each in the kind
  its effect makes (`MishkaAutomation.Trust.Gate.kind/1`); the tools are the operations the
  extensions declare (`MishkaAutomation.Tools.all/0`): a read is `read`, a change `undo`, one that
  makes something public `permanent`. A step type or tool of a risk class is drawn with its class,
  not its kind.

  ## Queries

    * `kinds/2`: one aggregate read of this month's step runs the gate met (three counts by kind:
      all, asked a person, refused), the person's site; every site for a master on All sites
      (`MishkaAutomation.StepRun`'s `:every_site`). The counts show no step, so they are read as
      the system for a site; the page itself is held to its permission.
    * `risks/2`: one aggregate read of this month's cards the person may read (one count by risk
      class, `MishkaAutomation.Wait`'s `:cards`), every site's for a master on All sites.
    * `blocked/2`: one read of the rules the person may read (with their sites for a master on
      All sites) and, when there is one, one aggregate read of this month's refusals (one count
      by rule).
    * `last_hits/1`: the last three steps one rule refused, with their runs' numbers and
      workflows' names: one read with two loads, when its drawer opens.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{BlockRule, Plugins, Scope, StepRun, Tools, Wait}
  alias MishkaAutomation.Trust.Gate

  import MishkaAutomationWeb.Overview.Parts, only: [number: 1]

  @counts %{
    "read" => {:read_calls, :read_asked, :read_refused},
    "undo" => {:undo_calls, :undo_asked, :undo_refused},
    "outside" => {:outside_calls, :outside_asked, :outside_refused},
    "permanent" => {:permanent_calls, :permanent_asked, :permanent_refused}
  }

  @tool_kinds %{read: "read", change: "undo", outside: "permanent"}

  @doc """
  Each kind of step as the matrix draws it: `key`, `name`, `eg`, `icon`, `tone`, `cells` (levels
  1 to 4), `doc`, `steps` (the keys of its step types and tools) and `month` (its calls this
  month in words), then the row after a failed check, which no step records yet (`sample?`).
  """
  @spec kinds(map(), DateTime.t()) :: [map()]
  def kinds(user, since) do
    counts = month_counts(user, since)
    steps = steps_by_kind()

    real =
      for key <- Gate.kinds() do
        key
        |> words()
        |> Map.merge(%{
          key: key,
          cells: Gate.cells(key),
          steps: Map.get(steps, key, []),
          month: month(counts, key),
          sample?: false
        })
      end

    real ++ [failed()]
  end

  @doc """
  The risk classes the installed plugins bring, in their order: `key`, `name`, `text` (what it
  covers) and `asked`, how many cards `user` may read asked a person about a step of it since
  `since` (a card the level gate opened for that step, or an approval that covered it).
  """
  @spec risks(map(), DateTime.t()) :: [map()]
  def risks(user, since) do
    classes = Plugins.infos(:risk_classes)
    asked = asked(user, since, Enum.map(classes, & &1.key))

    for class <- classes,
        do: %{
          key: class.key,
          name: class.label,
          text: class.summary,
          asked: asked[class.key] || 0
        }
  end

  defp asked(_user, _since, []), do: %{}

  defp asked(user, since, keys) do
    named = Enum.with_index(keys, fn key, index -> {:"class_#{index}", key} end)
    cards = Ash.Query.filter(Wait, kind == :decision and inserted_at >= ^since)

    aggregates =
      for {name, key} <- named,
          do: {name, :count, query: Ash.Query.filter(cards, risk_class == ^key)}

    Wait
    |> Ash.Query.for_read(:cards, %{}, actor: user, tenant: user.site_id)
    |> Ash.aggregate(aggregates, actor: user, tenant: user.site_id)
    |> case do
      {:ok, counts} -> Map.new(named, fn {name, key} -> {key, counts[name] || 0} end)
      {:error, _error} -> %{}
    end
  end

  @doc """
  The rules of the site's blocklist `user` may read, the oldest first: `id` (also `key`), `rule`
  (its pattern), `why`, `site` (its name, for a master on All sites), `site_id`, `refused` (its
  refusals since `since`) and `hits`, those in words.
  """
  @spec blocked(map(), DateTime.t()) :: [map()]
  def blocked(user, since) do
    rules =
      BlockRule
      |> Ash.Query.for_read(Scope.action(user, :list), %{}, actor: user, tenant: user.site_id)
      |> Ash.read(actor: user, tenant: user.site_id)
      |> case do
        {:ok, rules} -> rules
        {:error, _error} -> []
      end

    refused = refused(user, since, rules)

    for rule <- rules do
      count = refused[rule.id] || 0

      %{
        id: rule.id,
        key: rule.id,
        rule: rule.pattern,
        why: rule.why,
        site_id: rule.site_id,
        site: site_name(rule),
        refused: count,
        hits: hits(count)
      }
    end
  end

  defp refused(_user, _since, []), do: %{}

  defp refused(user, since, rules) do
    named = Enum.with_index(rules, fn rule, index -> {:"rule_#{index}", rule} end)

    aggregates =
      for {name, rule} <- named do
        query =
          Ash.Query.filter(
            StepRun,
            site_id == ^rule.site_id and level_gate == :blocked and blocked_by == ^rule.pattern
          )

        {name, :count, query: query}
      end

    user
    |> counted(since)
    |> Ash.aggregate(aggregates, reader(user))
    |> case do
      {:ok, counts} -> Map.new(named, fn {name, rule} -> {rule.id, counts[name] || 0} end)
      {:error, _error} -> %{}
    end
  end

  defp hits(0), do: gettext("never tried this month")

  defp hits(count),
    do: ngettext("refused 1 time this month", "refused %{count} times this month", count)

  defp site_name(%{site: %{name: name}}) when is_binary(name), do: name
  defp site_name(_rule), do: nil

  @doc """
  The last three steps `rule` (one of `blocked/2`) refused, the newest first, as the drawer lists
  them: `{title, note}`, the workflow and the step, then the run's number and when.
  """
  @spec last_hits(map()) :: [{String.t(), String.t()}]
  def last_hits(%{site_id: site_id, rule: pattern}) do
    StepRun
    |> Ash.Query.filter(level_gate == :blocked and blocked_by == ^pattern)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.select([:id, :step_id, :type, :inserted_at, :run_id])
    |> Ash.Query.load(run: [:number, workflow: [:name]])
    |> Ash.Query.limit(3)
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, steps} -> Enum.map(steps, &hit/1)
      {:error, _error} -> []
    end
  end

  defp hit(step) do
    workflow = (step.run && step.run.workflow && step.run.workflow.name) || gettext("A workflow")

    {gettext(~s|%{workflow} tried "%{step}" (%{type})|,
       workflow: workflow,
       step: step.step_id,
       type: step.type
     ),
     gettext("run #%{number} · %{day}",
       number: step.run && step.run.number,
       day: Calendar.strftime(step.inserted_at, "%-d %b %H:%M")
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
    |> case do
      {:ok, counts} -> counts
      {:error, _error} -> %{}
    end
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

  defp month(counts, kind) do
    {calls, asked, refused} = @counts[kind]
    month_text(counts[calls] || 0, counts[asked] || 0, counts[refused] || 0)
  end

  defp month_text(0, _asked, _refused), do: gettext("No calls this month yet")

  defp month_text(calls, 0, _refused),
    do:
      ngettext(
        "1 call this month, none asked a person",
        "%{n} calls this month, none asked a person",
        calls,
        n: number(calls)
      )

  defp month_text(calls, asked, 0),
    do:
      ngettext(
        "1 call this month, %{asked} asked a person first",
        "%{n} calls this month, %{asked} asked a person first",
        calls,
        n: number(calls),
        asked: number(asked)
      )

  defp month_text(calls, asked, refused),
    do:
      ngettext(
        "1 call this month, %{asked} asked a person first, %{refused} refused",
        "%{n} calls this month, %{asked} asked a person first, %{refused} refused",
        calls,
        n: number(calls),
        asked: number(asked),
        refused: number(refused)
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
          kind = Map.get(@tool_kinds, tool.risk),
          kind != nil,
          do: {kind, tool.name}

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
          "It cannot be undone, or undoing it is costly: a published post, a merged branch, a refund."
        )
    }

  # TODO: count the steps after a failed check, and hold them, once checks record their verdicts
  defp failed,
    do: %{
      key: "failed",
      name: gettext("After a failed check"),
      eg: gettext("any step, any kind"),
      icon: "beaker",
      tone: :bad,
      cells: [:wait, :wait, :wait, :wait],
      doc:
        gettext(
          "When a check on the step before failed, or could not give a verdict, the next step waits for a person at every level."
        ),
      steps: [],
      month: gettext("Not counted yet: checks do not record their verdicts."),
      sample?: true
    }
end
