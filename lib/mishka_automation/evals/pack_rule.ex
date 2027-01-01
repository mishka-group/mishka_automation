# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PackRule do
  @moduledoc """
  Who may make a pack of checks weaker on a site (#420): a pack follows the rule of its checks. One person sets,
  takes out or switches off what holds no check of security; anything else takes a second person. `two_people?/1`
  is the one answer to that, for a single check and for a whole pack, and the page asks it for its words too.

  The question is a card in Decisions for whoever holds all of Automation on the site, which whoever asks can't
  answer. What is asked waits in `overrides` of the `MishkaAutomation.CheckPack`, under `"asked"`: by the
  check's id, or by `whole/0` when the pack is to be switched off. One question at a time for each.

  | What | By one person | Asked | Done by the yes |
  |---|---|---|---|
  | a check is on later, or only writes down | `set_check` | `ask_check` | `check_agreed` |
  | a check a person added leaves its pack | `remove_check` | `ask_remove_check` | `check_agreed` |
  | a pack is switched off | `switch_off` | `ask_switch_off` | `check_agreed` |

  A pack that is taken off a step is the workflow's own change: the Audit and what a version changed say it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{API, CheckPack, People}
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Evals.{Packs, Profile}
  alias MishkaAutomationWeb.Routes

  # No check has it for its id.
  @whole "*"

  @doc "Whether a second person is needed to make this check, or this pack, weaker: it is a check of security, or holds one."
  @spec two_people?(Packs.t() | Packs.check()) :: boolean()
  def two_people?(%{checks: checks}), do: Enum.any?(checks, &two_people?/1)
  def two_people?(%{security: security?}), do: security?

  @doc "Whether `what` may be made weaker `:alone`, or with a `:second` person, who is not asked for nothing."
  @spec allowed(:alone | :second, Packs.t() | Packs.check()) :: :ok | {:error, String.t()}
  def allowed(mode, what) do
    case {mode, two_people?(what)} do
      {:alone, true} -> {:error, refusal(what)}
      {:second, false} -> {:error, gettext("No second person is needed: set it yourself.")}
      _may -> :ok
    end
  end

  defp refusal(%{checks: _checks}),
    do:
      gettext(
        "This pack holds a security check, so one person can't switch it off. Ask for a second one."
      )

  defp refusal(_check),
    do:
      gettext(
        "This is a security check, so one person can't make it weaker. Ask for a second one."
      )

  @doc "The name the question of a whole pack is kept under, beside the ids of its checks."
  @spec whole() :: String.t()
  def whole, do: @whole

  @doc "What waits for a second person about the check `id` of `pack`, or about the pack itself, or nil."
  @spec asked(CheckPack.t() | nil, String.t()) :: map() | nil
  def asked(pack, id \\ @whole)
  def asked(nil, _id), do: nil
  def asked(%{overrides: overrides}, id), do: overrides[id]["asked"]

  @doc "What is kept of a change: `set`, with why, who and when."
  @spec said(map(), String.t() | nil, map() | nil) :: map()
  def said(set, why, actor),
    do:
      Map.merge(set, %{
        "reason" => why,
        "by" => People.kept(actor),
        "at" => DateTime.to_iso8601(DateTime.utc_now())
      })

  @doc "The reason a person gave, which is asked for."
  @spec why(String.t() | nil) :: {:ok, String.t()} | {:error, String.t()}
  def why(reason) do
    case String.trim(reason || "") do
      "" -> {:error, gettext("Say why: it stays beside the check.")}
      why -> {:ok, why}
    end
  end

  @doc "The row of `pack` as it is now, locked, so two people who change it at the same time both keep theirs."
  @spec locked(CheckPack.t()) :: CheckPack.t()
  def locked(%{id: id, site_id: site_id}),
    do: Ash.get!(CheckPack, id, tenant: site_id, authorize?: false, lock: :for_update)

  @doc """
  The steps of `now` that no longer run security checks their packs had them run in `before`, two definitions of a
  workflow of `site_id`: a pack was taken off, or runs in a lighter profile. Each with the pack's name and the checks'.
  One query when a step's packs differ, none otherwise.
  """
  @spec lost(map() | nil, map(), String.t()) :: [
          %{step: String.t(), pack: String.t(), checks: [String.t()]}
        ]
  def lost(before, now, site_id) do
    were = lines(before)
    changed = for {id, lines} <- lines(now), was = were[id], was != lines, do: {id, was, lines}

    case changed |> Enum.flat_map(&elem(&1, 1)) |> Packs.keys() do
      [] ->
        []

      _named ->
        packs = changed |> Enum.flat_map(&(elem(&1, 1) ++ elem(&1, 2))) |> Packs.keys()
        packs = Packs.fetch(packs, site_id)
        Enum.flat_map(changed, &lost_of(&1, packs))
    end
  end

  defp lost_of({id, was, lines}, packs) do
    # Asked by the step itself, or by another pack, it still runs.
    kept =
      Enum.map(lines, & &1["check"]) ++
        Enum.map(secured(lines, packs), fn {_pack, check} -> check.check end)

    was
    |> secured(packs)
    |> Enum.reject(fn {_pack, check} -> check.check in kept end)
    |> Enum.group_by(&elem(&1, 0), fn {_pack, check} -> check.name || check.check end)
    |> Enum.map(fn {pack, checks} -> %{step: id, pack: pack, checks: checks} end)
  end

  # The security checks the packs of `lines` run, each with its pack's name.
  defp secured(lines, packs) do
    for line <- lines,
        {key, profile} <- List.wrap(Packs.named(line)),
        %{off: nil} = pack <- List.wrap(packs[key]),
        check <- pack.checks,
        two_people?(check) and Packs.on?(check, profile),
        do: {pack.name, check}
  end

  defp lines(%{"steps" => steps}) when is_list(steps),
    do: for(%{"id" => id} = step <- steps, into: %{}, do: {id, List.wrap(step["checks"])})

  defp lines(_none), do: %{}

  ## The card

  @doc "The name these cards are asked under."
  @spec plugin() :: String.t()
  def plugin, do: "Check packs"

  @doc "The card's key for the check `id` of the pack's row `pack`, and back."
  @spec card_key(String.t(), String.t()) :: String.t()
  def card_key(pack, id), do: pack <> ":" <> id

  @doc "The row and the check a card's key names, or nil."
  @spec card_of(String.t()) :: {String.t(), String.t()} | nil
  def card_of(key) do
    case String.split(key, ":", parts: 2) do
      [pack, id] -> {pack, id}
      _other -> nil
    end
  end

  @doc """
  After `pack` was changed about `id`: puts the question to a second person (`:ask`), or ends the one that waited in
  `before`, the row as it was, since a person settled it (`:set`).
  """
  @spec told(CheckPack.t(), CheckPack.t(), String.t(), :ask | :set, map() | nil) ::
          {:ok, CheckPack.t()} | {:error, term()}
  def told(pack, _before, id, :ask, actor),
    do: with({:ok, _card} <- API.ask_person(card(pack, id, actor)), do: {:ok, pack})

  def told(pack, before, id, :set, _actor) do
    if asked(before, id), do: ended(pack, id)
    {:ok, pack}
  end

  @doc "Ends every question that waits about `pack`, which is removed."
  @spec all_ended(CheckPack.t()) :: :ok
  def all_ended(%{overrides: overrides} = pack) do
    for {id, %{"asked" => %{}}} <- overrides, do: ended(pack, id)
    :ok
  end

  defp ended(pack, id) do
    why =
      plain("default", gettext_noop("A person changed the check or took the question back"), [])

    _gone_or_off = API.withdraw(pack.site_id, plugin(), card_key(pack.id, id), why)
    :ok
  end

  defp card(row, id, actor) do
    pack = Packs.of_row(row)
    asked = asked(row, id)
    {title, question, link} = words(id, asked, pack)

    %{
      site_id: row.site_id,
      extension: plugin(),
      key: card_key(row.id, id),
      title: title,
      question: question,
      why:
        plain(
          "default",
          gettext_noop("{$who} asks for it: \"{$why}\". That takes a second person."),
          who: asked["by"] || plugin(),
          why: String.trim_trailing(asked["reason"], ".")
        ),
      asks: ["permission:" <> Audience.reads_all_name()],
      not_by: actor && actor.id,
      link: Routes.checks_path(link)
    }
  end

  defp words(@whole, _asked, pack) do
    security = for %{security: true} = check <- pack.checks, do: check.name || check.check

    {plain("default", gettext_noop("Switch off the pack \"{$pack}\" with its security checks?"),
       pack: pack.name
     ),
     plain(
       "default",
       gettext_noop(
         "Every step that uses the pack \"{$pack}\" would run without its checks from the next run on. It holds security checks ({$checks}), so one person can't do this alone."
       ),
       pack: pack.name,
       checks: Enum.join(security, ", ")
     ), %{"pack" => pack.key}}
  end

  defp words(id, asked, pack) do
    check = Enum.find(pack.checks, &(&1.id == id))
    check = %{check | name: check.name || check.check}

    {plain("default", gettext_noop("Make the security check \"{$check}\" weaker?"),
       check: String.slice(check.name, 0, 90)
     ),
     plain(
       "default",
       gettext_noop(
         "{$what} It is a security check of the pack \"{$pack}\", so one person can't do this alone. A yes holds for every step that uses the pack, from its next run."
       ),
       what: does(asked, check),
       pack: pack.name
     ), %{"pack" => pack.key, "check" => id}}
  end

  defp does(%{"remove" => true}, check),
    do:
      plain("default", gettext_noop("\"{$check}\" would leave the pack, and no step asks it."),
        check: check.name
      )

  defp does(%{"from" => from, "when_fails" => "note"}, check) when is_binary(from),
    do:
      plain(
        "default",
        gettext_noop(
          "\"{$check}\" would be on from {$profile} only, and only write down what it finds."
        ),
        check: check.name,
        profile: Profile.label(Profile.named(from))
      )

  defp does(%{"when_fails" => "note"}, check),
    do:
      plain(
        "default",
        gettext_noop("\"{$check}\" would only write down what it finds, and stop no step."),
        check: check.name
      )

  defp does(%{"from" => from}, check),
    do:
      plain("default", gettext_noop("\"{$check}\" would be on from {$profile} only."),
        check: check.name,
        profile: Profile.label(Profile.named(from))
      )
end
