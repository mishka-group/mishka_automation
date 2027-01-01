# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SetPackCheck do
  @moduledoc """
  Says for one check of a `MishkaAutomation.CheckPack` from which profile it is on and whether it only
  writes down what it found (#420), a plugin's check too, with the row locked. It is kept in `overrides`
  by the check's id, with why, who and when. A check never does more than its pack brings it with:
  `:own` gives that back.

  Three actions use it:

    * `set_check`: one person's own. A check of security does not get weaker by it: it is refused and
      `ask_check` is named. Given neither `from` nor `when_fails`, it takes back a question that waits;
    * `ask_check` (`ask: true`): asks a second person for a check of security, with a card in Decisions
      that whoever asks can't answer. What is asked waits in `"asked"` of the check's override, and one
      question at a time: the card says what the yes does;
    * `check_agreed` (`card: true`): the card was answered (`MishkaAutomation.Hooks.PackCheckAnswered`).

  Whatever a person sets ends a question that waits, and its card.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{API, People}
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Evals.{Packs, Profile}
  alias MishkaAutomationWeb.Routes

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

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    changeset
    |> Changeset.before_action(fn changeset ->
      locked = locked(changeset.data)
      asked = asked(changeset, mode(opts), actor)

      with {:ok, check} <- check(locked, asked.check_id),
           {:ok, entry} <- entry(asked, check, locked.overrides[check.id] || %{}) do
        put(%{changeset | data: locked}, check, entry)
      else
        {:error, message} -> Changeset.add_error(changeset, field: :check_id, message: message)
      end
    end)
    |> Changeset.after_action(&told(&1, &2, opts, actor))
  end

  defp asked(changeset, mode, actor),
    do:
      ~w(check_id from when_fails reason yes)a
      |> Map.new(&{&1, Changeset.get_argument(changeset, &1)})
      |> Map.merge(%{mode: mode, actor: actor})

  defp mode(opts) do
    cond do
      opts[:ask] -> :ask
      opts[:card] -> :card
      true -> :set
    end
  end

  defp locked(%{id: id, site_id: site_id}) do
    Ash.get!(MishkaAutomation.CheckPack, id,
      tenant: site_id,
      authorize?: false,
      lock: :for_update
    )
  end

  defp check(locked, id) do
    case Enum.find(Packs.of_row(locked).checks, &(&1.id == id)) do
      nil -> {:error, gettext("This check is not in the pack any more.")}
      check -> {:ok, check}
    end
  end

  defp put(changeset, %{id: id}, entry) do
    overrides =
      case Map.reject(entry, fn {_name, value} -> is_nil(value) end) do
        empty when empty == %{} -> Map.delete(changeset.data.overrides, id)
        kept -> Map.put(changeset.data.overrides, id, kept)
      end

    Changeset.force_change_attribute(changeset, :overrides, overrides)
  end

  ## What is kept of it

  # The card was answered: a yes does what was asked, a no leaves the check as it is.
  defp entry(%{mode: :card, yes: true, actor: actor}, _check, %{"asked" => %{} = asked}),
    do: {:ok, Map.put(asked, "agreed_by", People.kept(actor))}

  defp entry(%{mode: :card}, _check, before), do: {:ok, Map.delete(before, "asked")}

  defp entry(%{mode: :ask}, _check, %{"asked" => %{}}),
    do: {:error, gettext("A second person is asked about this check already.")}

  defp entry(%{from: nil, when_fails: nil, mode: :set}, _check, before),
    do: {:ok, Map.delete(before, "asked")}

  defp entry(asked, check, before) do
    with {:ok, from} <- from(asked.from, check, before["from"]),
         {:ok, note} <- note(asked.when_fails, check, before["when_fails"]),
         {:ok, weaker?} <- weaker(from, note, check),
         :ok <- alone(asked.mode, weaker?, check),
         {:ok, why} <- why(asked.reason, weaker?, before) do
      kept = %{"from" => from, "when_fails" => note}
      if from || note, do: written(asked, kept, why, before), else: {:ok, %{}}
    end
  end

  defp written(%{mode: mode, actor: actor}, kept, why, before) do
    said =
      Map.merge(kept, %{
        "reason" => why,
        "by" => People.kept(actor),
        "at" => DateTime.to_iso8601(DateTime.utc_now())
      })

    case mode do
      :ask -> {:ok, Map.put(before, "asked", said)}
      :set -> {:ok, said}
    end
  end

  # The profile it is on from when it is not the pack's own, and only a later one.
  defp from(nil, _check, before), do: {:ok, before}
  defp from(:own, _check, _before), do: {:ok, nil}

  defp from(from, %{own: %{from: own}}, _before) do
    case Packs.later?(from, own) do
      true ->
        {:ok, to_string(from)}

      false ->
        {:error,
         gettext("It is on from {$profile} in its pack already.", profile: Profile.label(own))}
    end
  end

  defp note(nil, _check, before), do: {:ok, before}
  defp note(:own, _check, _before), do: {:ok, nil}

  defp note(:note, %{runs: :place}, _before),
    do:
      {:error,
       gettext(
         "It checks code where the code is, so it can't be only written down. Use it from a later profile."
       )}

  defp note(:note, %{own: %{when_fails: "note"}}, _before),
    do: {:error, gettext("It only writes down what it found already.")}

  defp note(:note, _check, _before), do: {:ok, "note"}

  # Against what it does now.
  defp weaker(from, note, %{own: own, from: now, when_fails: does}) do
    from = if from, do: Profile.named(from), else: own.from
    does_then = note || own.when_fails

    case {from, does_then} do
      {^now, ^does} -> {:error, gettext("It is set like this already.")}
      _another -> {:ok, Packs.later?(from, now) or (does_then == "note" and does != "note")}
    end
  end

  defp alone(:set, true, %{security: true}),
    do:
      {:error,
       gettext(
         "This is a security check, so one person can't make it weaker. Ask for a second one."
       )}

  defp alone(:ask, weaker?, %{security: security?}) when not (weaker? and security?),
    do: {:error, gettext("No second person is needed: set it yourself.")}

  defp alone(_mode, _weaker?, _check), do: :ok

  defp why(reason, weaker?, before) do
    case {String.trim(reason || ""), weaker?} do
      {"", true} -> {:error, gettext("Say why: it stays beside the check.")}
      {"", false} -> {:ok, before["reason"]}
      {why, _weaker?} -> {:ok, why}
    end
  end

  ## The second person

  defp told(changeset, pack, opts, actor) do
    id = Changeset.get_argument(changeset, :check_id)

    case {mode(opts), get_in(changeset.data.overrides, [id, "asked"])} do
      {:ask, _none} -> with {:ok, _card} <- API.ask_person(card(pack, id, actor)), do: {:ok, pack}
      {:set, %{}} -> {ended(pack, id), pack}
      _nothing_asked -> {:ok, pack}
    end
  end

  @doc "Ends the card that asks about the check `id` of `pack`, if one waits: a person settled it meanwhile."
  @spec ended(MishkaAutomation.CheckPack.t(), String.t()) :: :ok
  def ended(pack, id) do
    why =
      plain("default", gettext_noop("A person changed the check or took the question back"), [])

    _gone_or_off = API.withdraw(pack.site_id, plugin(), card_key(pack.id, id), why)
    :ok
  end

  defp card(row, id, actor) do
    pack = Packs.of_row(row)
    check = Enum.find(pack.checks, &(&1.id == id))
    asked = row.overrides[id]["asked"]

    %{
      site_id: row.site_id,
      extension: plugin(),
      key: card_key(row.id, id),
      title:
        plain("default", gettext_noop("Make the security check \"{$check}\" weaker?"),
          check: String.slice(check.name, 0, 90)
        ),
      question:
        plain(
          "default",
          gettext_noop(
            "{$what} It is a security check of the pack \"{$pack}\", so one person can't do this alone. A yes holds for every step that uses the pack, from its next run."
          ),
          what: does(asked, check),
          pack: pack.name
        ),
      why:
        plain(
          "default",
          gettext_noop("{$who} asks for it: \"{$why}\". That takes a second person."),
          who: asked["by"] || plugin(),
          why: String.trim_trailing(asked["reason"], ".")
        ),
      asks: ["permission:" <> Audience.reads_all_name()],
      not_by: actor && actor.id,
      link: Routes.checks_path(%{"pack" => pack.key, "check" => id})
    }
  end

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
