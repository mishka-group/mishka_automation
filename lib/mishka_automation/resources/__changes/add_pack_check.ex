# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AddPackCheck do
  @moduledoc """
  Adds a check to a `MishkaAutomation.CheckPack`, or takes one out (`remove: true`), with the row
  locked, so two people who add at the same time both keep theirs. A check of security leaves with a second
  person's yes (`MishkaAutomation.Evals.PackRule`): `ask: true` asks them.

  A check names a check that is installed and reads a step, and its options are built by that check
  itself; a judge's never holds a step by itself. Any other key a caller sends is refused, so nothing
  a person types is run.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.{PackRule, Packs}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Workflow.Definition

  @most 20
  @keys ~w(check name options from when_fails timeout_seconds)

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    case {opts[:remove], opts[:ask]} do
      {true, ask?} -> removed(changeset, ask?, actor)
      _add -> Changeset.before_action(changeset, &add(&1, actor))
    end
  end

  defp add(changeset, actor) do
    locked = PackRule.locked(changeset.data)

    case put(locked.checks, changeset, actor) do
      {:ok, checks} ->
        Changeset.force_change_attribute(%{changeset | data: locked}, :checks, checks)

      {:error, message} ->
        Changeset.add_error(changeset, field: :check, message: message)
    end
  end

  defp removed(changeset, ask?, actor) do
    id = Changeset.get_argument(changeset, :check_id)
    mode = if ask?, do: :ask, else: :set

    changeset
    |> Changeset.before_action(fn changeset ->
      locked = PackRule.locked(changeset.data)
      added = Enum.find(Packs.of_row(locked).checks, &(&1.id == id and &1.made != nil))

      case added && left(mode, added, locked, Changeset.get_argument(changeset, :reason), actor) do
        {:ok, set} ->
          Changeset.force_change_attributes(%{changeset | data: locked}, set)

        nil ->
          message = gettext("This check is not in the pack any more.")
          Changeset.add_error(changeset, field: :check, message: message)

        {:error, message} ->
          Changeset.add_error(changeset, field: :check, message: message)
      end
    end)
    |> Changeset.after_action(&PackRule.told(&2, &1.data, id, mode, actor))
  end

  # What was set on a check goes with it, and the question somebody is asked about it.
  defp left(:set, %{id: id} = check, pack, _reason, _actor) do
    with :ok <- PackRule.allowed(:alone, check),
         do:
           {:ok,
            %{
              checks: Enum.reject(pack.checks, &(&1["id"] == id)),
              overrides: Map.delete(pack.overrides, id)
            }}
  end

  defp left(:ask, %{id: id} = check, pack, reason, actor) do
    with :ok <- PackRule.allowed(:second, check),
         nil <- PackRule.asked(pack, id),
         {:ok, why} <- PackRule.why(reason) do
      asked = PackRule.said(%{"remove" => true}, why, actor)
      set = Map.put(pack.overrides[id] || %{}, "asked", asked)
      {:ok, %{overrides: Map.put(pack.overrides, id, set)}}
    else
      %{} -> {:error, gettext("A second person is asked about this check already.")}
      {:error, message} -> {:error, message}
    end
  end

  defp put(checks, changeset, actor) do
    given = Changeset.get_argument(changeset, :check)

    with :ok <- room(checks),
         {:ok, check} <- built(text(given)),
         do: {:ok, checks ++ [added(check, actor)]}
  end

  defp room(checks) do
    if length(checks) < @most,
      do: :ok,
      else: {:error, gettext("A pack takes at most {$count} added checks.", count: @most)}
  end

  defp text(given), do: Map.new(given, fn {key, value} -> {to_string(key), value} end)

  defp built(given) do
    case Map.keys(given) -- @keys do
      [] -> valid(given)
      [key | _more] -> {:error, gettext("A check has no {$key}.", key: key)}
    end
  end

  defp valid(given) do
    from = given["from"] || "standard"
    name = given["name"] |> to_string() |> String.trim()

    cond do
      Packs.named(given) -> {:error, gettext("A pack holds checks, not packs.")}
      from not in Packs.profiles() -> {:error, gettext("Pick from which profile it is on.")}
      String.length(name) > 60 -> {:error, gettext("Its name has at most 60 letters.")}
      true -> checked(given, %{"from" => from, "name" => name})
    end
  end

  # The step's own rule for a check: installed, reads a step, takes these options.
  defp checked(given, more) do
    step = Map.take(given, ~w(check options when_fails timeout_seconds))

    case Definition.checks(%{id: "step", checks: [step]}) do
      {:ok, [built]} -> {:ok, built |> kept() |> Map.merge(more)}
      {:error, [%{message: message} | _more]} -> {:error, message}
    end
  end

  defp kept(built),
    do: %{
      "check" => built.check,
      "options" => built.options,
      "when_fails" => built.when_fails,
      "timeout_seconds" => built.timeout_seconds,
      # Said once its plugin is gone too, so it still leaves with two people.
      "security" => security?(built.check)
    }

  defp security?(key) do
    case Plugins.fetch(:checks, key) do
      {:ok, grader} -> Plugins.values(grader).security
      :error -> false
    end
  end

  defp added(check, actor) do
    check
    |> Map.merge(%{
      "id" => Ash.UUID.generate(),
      "added_at" => DateTime.to_iso8601(DateTime.utc_now()),
      "added_by" => actor && Map.get(actor, :id)
    })
    |> Map.update!("name", &if(&1 == "", do: nil, else: &1))
  end
end
