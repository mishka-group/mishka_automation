# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.AddPackCheck do
  @moduledoc """
  Adds a check to a `MishkaAutomation.CheckPack`, or takes one out (`remove: true`), with the row
  locked, so two people who add at the same time both keep theirs.

  A check names a check that is installed and reads a step, and its options are built by that check
  itself; a judge's never holds a step by itself. Any other key a caller sends is refused, so nothing
  a person types is run.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Resources.Changes.SetPackCheck
  alias MishkaAutomation.Workflow.Definition

  @most 20
  @keys ~w(check name options from when_fails timeout_seconds)

  @impl true
  def change(changeset, opts, context) do
    changeset
    |> Changeset.before_action(fn changeset ->
      locked = locked(changeset.data)

      case put(opts[:remove], locked.checks, changeset, context.actor) do
        {:ok, checks} ->
          %{changeset | data: locked}
          |> Changeset.force_change_attribute(:checks, checks)
          |> forgotten(opts[:remove])

        {:error, message} ->
          Changeset.add_error(changeset, field: :check, message: message)
      end
    end)
  end

  defp locked(%{id: id, site_id: site_id}) do
    Ash.get!(MishkaAutomation.CheckPack, id,
      tenant: site_id,
      authorize?: false,
      lock: :for_update
    )
  end

  # What was set on a check goes with it, and the question somebody is asked about it.
  defp forgotten(%{data: %{overrides: overrides} = pack} = changeset, true) do
    id = Changeset.get_argument(changeset, :check_id)
    if overrides[id]["asked"], do: SetPackCheck.ended(pack, id)
    Changeset.force_change_attribute(changeset, :overrides, Map.delete(overrides, id))
  end

  defp forgotten(changeset, _add), do: changeset

  defp put(true, checks, changeset, _actor) do
    id = Changeset.get_argument(changeset, :check_id)

    case Enum.split_with(checks, &(&1["id"] == id)) do
      {[], _checks} -> {:error, gettext("This check is not in the pack any more.")}
      {_gone, left} -> {:ok, left}
    end
  end

  defp put(_add, checks, changeset, actor) do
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
      "timeout_seconds" => built.timeout_seconds
    }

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
