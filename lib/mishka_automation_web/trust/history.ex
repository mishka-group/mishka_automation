# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.History do
  @moduledoc """
  The words of one entry of the level history (`MishkaAutomation.LevelChange`), as the Trust
  page's History (#168), One workflow's Trust tab, the builder's Level drawer
  (`MishkaAutomationWeb.Builder.RunLog.Level`) and the history file say it: its kind in a word
  (`kind_name/1`), what it did (`title/1`), why and by whom (`note/2`), and its dot.

  The kinds are `raised`, `dropped`, `refused`, `undone`, `created`, `closed` (the workflow was
  archived, paused or moved under an open request; `from` and `level` are the move it asked for)
  and `expired` (nobody answered it in the site's days); their reason says why ("Closed: the
  workflow was archived."). A raise made before its rule was met (`anyway`) says so, with its
  reason and the lines that were missing (`evidence["missing"]`). A kind this module does not know
  yet is said in general words, never as an error. An entry the reader made says "By you", as
  Decisions says "You". An entry whose workflow was deleted keeps its name (`workflow_name`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.TrustRule
  alias MishkaAutomationWeb.Trust.When
  alias MishkaAutomationWeb.Workflow.RuleWindow

  @kinds [:raised, :dropped, :refused, :undone, :closed, :expired, :rule, :created]

  @doc "The kind of an entry in a word: Raised, Lowered, Refused, Taken back, Closed, Expired, Rule."
  @spec kind_name(atom() | String.t()) :: String.t()
  def kind_name(kind) when is_binary(kind),
    do: kind_name(Enum.find(@kinds, :changed, &(Atom.to_string(&1) == kind)))

  def kind_name(:raised), do: gettext("Raised")
  def kind_name(:dropped), do: gettext("Lowered")
  def kind_name(:refused), do: gettext("Refused")
  def kind_name(:undone), do: gettext("Taken back")
  def kind_name(:closed), do: gettext("Closed")
  def kind_name(:expired), do: gettext("Expired")
  def kind_name(:rule), do: gettext("Rule")
  def kind_name(:created), do: gettext("Created")
  def kind_name(_kind), do: gettext("Changed")

  @doc """
  The dot of an entry: grey when made, closed, expired, taken back or given a rule, green when raised, amber when
  refused, rose when lowered.
  """
  @spec dot(map()) :: String.t()
  def dot(%{kind: :refused}), do: "bg-[#e0a23a]"
  def dot(%{kind: kind}) when kind in [:undone, :closed, :expired], do: "bg-[#a8a5a0]"
  def dot(%{kind: :raised}), do: "bg-[#1f9d6b]"
  def dot(%{kind: :dropped}), do: "bg-[#c8546d]"
  def dot(%{from: from, level: level}) when is_integer(from) and level > from, do: "bg-[#1f9d6b]"
  def dot(%{from: from, level: level}) when is_integer(from) and level < from, do: "bg-[#c8546d]"
  def dot(_entry), do: "bg-[#a8a5a0]"

  @doc ~s(The tone of an entry's badge: `:ok` raised, `:danger` lowered, `:mute` the rest.)
  @spec tone(map()) :: :ok | :danger | :mute
  def tone(%{kind: :raised}), do: :ok
  def tone(%{kind: :dropped}), do: :danger
  def tone(_entry), do: :mute

  @doc """
  What an entry did: "Raised from level 2 to level 3, until the end of Jan 4, 2027", "Closed: the
  workflow changed".
  """
  @spec title(map()) :: String.t()
  def title(%{kind: :raised, until: %DateTime{} = until} = entry),
    do:
      gettext("{$raised}, {$until}",
        raised: title(%{entry | until: nil}),
        until: When.until(until, entry.site_id)
      )

  def title(%{kind: :refused, level: level}),
    do: gettext("Asked for level {$n}, refused", n: level)

  def title(%{kind: :rule, evidence: %{"site_rule" => _values}}),
    do: gettext("It was changed. A workflow with its own rule keeps that one.")

  def title(%{kind: :rule, evidence: %{"rule" => %{"to" => nil}}}),
    do: gettext("It goes by the site's rule again")

  def title(%{kind: :rule, evidence: %{"rule" => %{"from" => %{}}}}),
    do: gettext("Its own rule was changed")

  def title(%{kind: :rule}), do: gettext("It got its own rule")

  def title(%{kind: :undone, from: level, level: level}),
    do: gettext("The refusal was taken back")

  def title(%{kind: :undone, from: from}),
    do: gettext("The raise to level {$n} was taken back", n: from)

  def title(%{kind: :closed, level: level}),
    do: gettext("The request for level {$n} was closed", n: level)

  def title(%{kind: :expired, level: level}),
    do: gettext("The request for level {$n} expired", n: level)

  def title(%{kind: :raised, anyway: anyway, from: from, level: level})
      when is_binary(anyway) and anyway != "",
      do:
        gettext("Raised from level {$from} to level {$to} before its rule was met",
          from: from,
          to: level
        )

  def title(%{kind: :created, level: level}), do: gettext("Created at level {$n}", n: level)
  def title(%{from: nil, level: level}), do: gettext("Created at level {$n}", n: level)

  def title(%{from: from, level: level}) when is_integer(from) and level > from,
    do: gettext("Raised from level {$from} to level {$to}", from: from, to: level)

  def title(%{from: from, level: level}) when is_integer(from) and level < from,
    do: gettext("Lowered from level {$from} to level {$to}", from: from, to: level)

  def title(%{level: level}), do: gettext("Level {$n}", n: level)

  @doc """
  Why and by whom, under an entry (its `by_text` loaded), for the reader `me` (their id, or nil):
  "By Owen Ward" when it was made, "Approved by Alex Brandt after 34 clean runs" when raised, who
  refused and why, the reason and who when lowered, "By itself" when it dropped by itself or a
  request closed or expired, and who took an answer back. An entry `me` made says "By you…".
  """
  @spec note(map(), String.t() | nil) :: String.t()
  def note(entry, me \\ nil)

  def note(entry, me) when not is_map_key(entry, :kind),
    do: entry |> Map.put(:kind, inferred(entry)) |> note(me)

  def note(%{kind: kind, by_id: nil} = entry, _me) when kind in [:closed, :expired, :dropped] do
    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By itself")
      reason -> reason
    end
  end

  def note(%{kind: :raised, anyway: anyway} = entry, me)
      when is_binary(anyway) and anyway != "" do
    gettext("Raised before its rule was met: {$reason}. Missing then: {$lines}. By {$who}.",
      reason: String.trim_trailing(anyway, "."),
      lines: missing_text(Map.get(entry, :evidence)),
      who: anyway_who(entry, me)
    )
  end

  def note(%{kind: :rule} = entry, me) do
    [said(%{entry | reason: full_stop(entry.reason)}, me), rule_text(entry.evidence)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  def note(entry, me), do: said(entry, me)

  defp said(%{by_id: id} = entry, id) when is_binary(id), do: your_note(entry)
  defp said(entry, _me), do: their_note(entry)

  defp full_stop(reason) when reason in [nil, ""], do: nil
  defp full_stop(reason), do: String.trim_trailing(reason, ".") <> "."

  # The numbers of a rule's entry: what it goes by since, what it went by before, and which were easier.
  defp rule_text(%{"rule" => %{"to" => to, "from" => from, "site" => site} = rule}) do
    now = gettext("Now: {$rule}.", rule: rule_words(to || site))
    before = gettext("Before: {$rule}.", rule: rule_words(from || site))

    Enum.join([now, before | easier(rule["looser"], to, site)], " ")
  end

  defp rule_text(_evidence), do: nil

  # Each easier number with the site's beside it, in brackets as the rule's card has it.
  defp easier([_one | _more] = names, own, site) do
    numbers =
      for name <- Enum.map(TrustRule.numbers(), &Atom.to_string/1),
          name in names,
          do: easier_words(name, own[name], site[name])

    [gettext("Easier than the site's rule: {$numbers}.", numbers: Enum.join(numbers, "; "))]
  end

  defp easier(_none, _own, _site), do: []

  defp easier_words("runs", own, site),
    do: gettext("it may ask after {$own} runs (site: {$site})", own: own, site: site)

  defp easier_words("in_a_row", own, site),
    do:
      gettext(
        ".input {$own :number}\n.match $own\none {{only the last run must be good (site: {$site})}}\n* {{only the last {$own} in a row must be good (site: {$site})}}",
        own: own,
        site: site
      )

  defp easier_words("drop_after", own, site),
    do:
      gettext("it drops only after {$own} failed runs in a row (site: {$site})",
        own: own,
        site: site
      )

  defp easier_words("drop_checks", own, site),
    do:
      gettext("it drops only after {$own} runs in a row held by a check (site: {$site})",
        own: own,
        site: site
      )

  defp rule_words(rule) do
    numbers = Map.new(TrustRule.numbers(), &{&1, rule[Atom.to_string(&1)]})

    gettext("{$up}; down after {$down}",
      up: RuleWindow.up(numbers),
      down: RuleWindow.down(numbers)
    )
  end

  @doc "The runs its checks held before a drop, `id` and `number` each; none for any other entry."
  @spec held_runs(map()) :: [map()]
  def held_runs(%{evidence: %{"held_runs" => [_one | _more] = runs}}), do: runs
  def held_runs(_entry), do: []

  defp inferred(%{from: from, level: level}) when is_integer(from) and level > from, do: :raised
  defp inferred(%{from: from, level: level}) when is_integer(from) and level < from, do: :dropped
  defp inferred(_entry), do: :created

  defp their_note(%{kind: :created} = entry), do: gettext("By {$who}", who: who(entry))
  defp their_note(%{kind: :undone} = entry), do: gettext("Taken back by {$who}", who: who(entry))

  defp their_note(%{kind: :refused} = entry) do
    case entry.reason do
      reason when reason in [nil, ""] -> gettext("Refused by {$who}", who: who(entry))
      reason -> gettext("Refused by {$who}: {$reason}", who: who(entry), reason: reason)
    end
  end

  defp their_note(%{kind: :raised} = entry) do
    approved = approved(entry, Map.get(entry, :evidence))

    case entry.reason do
      reason when reason in [nil, ""] -> approved
      reason -> gettext("{$approved}. {$reason}", approved: approved, reason: reason)
    end
  end

  defp their_note(entry) do
    who = who(entry)

    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By {$who}", who: who)
      reason -> gettext("{$reason} · {$who}", reason: reason, who: who)
    end
  end

  defp your_note(%{kind: :created}), do: gettext("By you")
  defp your_note(%{kind: :undone}), do: gettext("Taken back by you")

  defp your_note(%{kind: :raised} = entry) do
    after_runs =
      case Map.get(entry, :evidence) do
        %{"clean" => clean} when is_integer(clean) ->
          gettext("By you, after {$n} clean runs", n: clean)

        _none ->
          gettext("By you")
      end

    case entry.reason do
      reason when reason in [nil, ""] -> after_runs
      reason -> gettext("{$approved}. {$reason}", approved: after_runs, reason: reason)
    end
  end

  defp your_note(entry) do
    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By you")
      reason -> gettext("By you: {$reason}", reason: reason)
    end
  end

  defp approved(entry, %{"clean" => clean}) when is_integer(clean),
    do: gettext("Approved by {$who} after {$n} clean runs", who: who(entry), n: clean)

  defp approved(entry, _evidence), do: gettext("Approved by {$who}", who: who(entry))

  defp anyway_who(%{by_id: id}, id) when is_binary(id), do: gettext("you")
  defp anyway_who(entry, _me), do: who(entry)

  defp missing_text(%{"missing" => [_ | _] = lines}),
    do: Enum.map_join(lines, ", ", &MishkaAutomation.Trust.Checklist.name/1)

  defp missing_text(_evidence), do: gettext("not kept")

  defp who(%{by_text: text}) when is_binary(text), do: text
  defp who(%{by: %{email: _email} = person}), do: MishkaAutomation.People.display(person)
  defp who(_entry), do: gettext("someone")

  @doc """
  The name of the workflow an entry is about: its workflow's name when the workflow is read, else
  the name kept on the entry (`workflow_name`, kept when the workflow is deleted), "The site's rule" for a
  change of it, else "A workflow".
  """
  @spec workflow_name(map()) :: String.t()
  def workflow_name(%{workflow: %{name: name}}) when is_binary(name), do: name
  def workflow_name(%{workflow_name: name}) when is_binary(name), do: name
  def workflow_name(%{evidence: %{"site_rule" => _values}}), do: gettext("The site's rule")
  def workflow_name(_entry), do: gettext("A workflow")

  @doc ~s(What the evidence kept with a raise said, in a sentence; "No numbers were kept with it.")
  @spec evidence_text(map() | nil) :: String.t()
  def evidence_text(%{"runs" => runs, "clean" => clean}) when is_integer(runs),
    do:
      gettext("{$runs} runs at that level, the last {$clean} in a row finished well.",
        runs: runs,
        clean: clean
      )

  def evidence_text(_evidence), do: gettext("No numbers were kept with it.")
end
