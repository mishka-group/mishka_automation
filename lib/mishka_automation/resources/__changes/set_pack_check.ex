# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SetPackCheck do
  @moduledoc """
  Says for one check of a `MishkaAutomation.CheckPack` from which profile it is on and whether it only
  writes down what it found (#420), a plugin's check too, with the row locked. It is kept in `overrides`
  by the check's id, with why, who and when. A check never does more than its pack brings it with:
  `:own` gives that back.

  Two actions use it:

    * `set_check`: one person's own. What takes a second person (`MishkaAutomation.Evals.PackRule`) is refused and
      `ask_check` is named. Given neither `from` nor `when_fails`, it takes back a question that waits;
    * `ask_check` (`ask: true`): asks that second person, with a card in Decisions. What is asked waits in
      `"asked"` of the check's override, and one question at a time: the card says what the yes does.

  Whatever a person sets ends a question that waits, and its card.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.{PackRule, Packs, Profile}

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    mode = if opts[:ask], do: :ask, else: :set

    changeset
    |> Changeset.before_action(fn changeset ->
      locked = PackRule.locked(changeset.data)
      asked = asked(changeset, mode, actor)

      with {:ok, check} <- check(locked, asked.check_id),
           {:ok, entry} <- entry(asked, check, locked.overrides[check.id] || %{}) do
        put(%{changeset | data: locked}, check, entry)
      else
        {:error, message} -> Changeset.add_error(changeset, field: :check_id, message: message)
      end
    end)
    |> Changeset.after_action(
      &PackRule.told(&2, &1.data, Changeset.get_argument(&1, :check_id), mode, actor)
    )
  end

  defp asked(changeset, mode, actor),
    do:
      ~w(check_id from when_fails reason)a
      |> Map.new(&{&1, Changeset.get_argument(changeset, &1)})
      |> Map.merge(%{mode: mode, actor: actor})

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

  defp entry(%{mode: :ask}, _check, %{"asked" => %{}}),
    do: {:error, gettext("A second person is asked about this check already.")}

  defp entry(%{from: nil, when_fails: nil, mode: :set}, _check, before),
    do: {:ok, Map.delete(before, "asked")}

  defp entry(asked, check, before) do
    with {:ok, from} <- from(asked.from, check, before["from"]),
         {:ok, note} <- note(asked.when_fails, check, before["when_fails"]),
         {:ok, weaker?} <- weaker(from, note, check),
         :ok <- allowed(asked.mode, weaker?, check),
         {:ok, why} <- why(asked.reason, weaker?, before) do
      kept = %{"from" => from, "when_fails" => note}
      if from || note, do: written(asked, kept, why, before), else: {:ok, %{}}
    end
  end

  defp written(%{mode: :ask, actor: actor}, kept, why, before),
    do: {:ok, Map.put(before, "asked", PackRule.said(kept, why, actor))}

  defp written(%{mode: :set, actor: actor}, kept, why, _before),
    do: {:ok, PackRule.said(kept, why, actor)}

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

  defp allowed(:set, false, _check), do: :ok
  defp allowed(:set, true, check), do: PackRule.allowed(:alone, check)
  defp allowed(:ask, true, check), do: PackRule.allowed(:second, check)
  defp allowed(:ask, false, check), do: PackRule.allowed(:second, %{check | security: false})

  defp why(reason, true, _before), do: PackRule.why(reason)

  defp why(reason, false, before) do
    case String.trim(reason || "") do
      "" -> {:ok, before["reason"]}
      why -> {:ok, why}
    end
  end
end
