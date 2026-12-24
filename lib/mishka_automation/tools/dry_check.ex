# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.DryCheck do
  @moduledoc """
  Whether a tool's own action would take what a step hands it, without saving anything (#330): the
  action's changeset is built for real (`Ash.Changeset.for_create/4`, `for_update/4`,
  `for_destroy/4`, or the input of a generic action) as the person the step acts for, on the site, so
  its inputs, its validations and the `change/3` of its changes speak; then its policies are asked
  with no query (`Ash.can/3`). Nothing is submitted, so no hook of the action runs. An update or a
  removal reads its record first, as the call does.

  What only a save can tell is said, never guessed: a validation that runs as it is saved
  (`before_action? true`), whether a value that must be unique is free, and a policy that needs the
  saved record.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias Ash.Resource.Validation
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Tools

  @doc """
  What the action of `tool` answers `args` with; `opts` are the call's (`:actor`, `:tenant`,
  `:context`).
  """
  @spec check(Tools.t(), map(), keyword()) :: StepType.DryCheck.answer()
  def check(%{resource: resource, action: name} = tool, args, opts) do
    with %{type: type} = action when type != :read <- Info.action(resource, name),
         {:ok, subject} <- subject(action, resource, args, opts) do
      subject |> valid(tool) |> allowed(tool, action, opts)
    else
      {:error, _not_reached} -> {:refuses, refused(tool, gettext("there is no such record."))}
      _reads_or_gone -> {:unknown, StepType.DryCheck.untried()}
    end
  end

  defp subject(%{type: :create} = action, resource, args, opts),
    do: {:ok, Ash.Changeset.for_create(resource, action.name, args, opts)}

  defp subject(%{type: :action} = action, resource, args, opts),
    do: {:ok, Ash.ActionInput.for_action(resource, action.name, args, opts)}

  defp subject(%{type: type} = action, resource, args, opts) do
    {id, args} = Map.pop(args, "id")

    with {:ok, record} <- Ash.get(resource, id, opts) do
      case type do
        :update -> {:ok, Ash.Changeset.for_update(record, action.name, args, opts)}
        :destroy -> {:ok, Ash.Changeset.for_destroy(record, action.name, args, opts)}
      end
    end
  end

  defp valid(%{valid?: true} = subject, _tool), do: {:ok, subject}

  defp valid(%{errors: errors}, tool) do
    why =
      errors
      |> Ash.Error.to_error_class()
      |> MishkaGervaz.Errors.extract_error_message(tool.resource)

    {:refuses, refused(tool, why)}
  end

  defp allowed({:ok, subject}, tool, action, opts) do
    asked = [tenant: opts[:tenant], run_queries?: false, maybe_is: :maybe]

    case Ash.can(subject, opts[:actor], asked) do
      {:ok, true} ->
        {:accepts, accepted(tool, only_saved(subject, action))}

      {:ok, :maybe} ->
        {:unknown,
         gettext("Not checked: only saving can tell whether the person it acts for may do this.")}

      _forbidden ->
        {:refuses, refused(tool, gettext("the person it acts for may not do this."))}
    end
  end

  defp allowed({:refuses, _why} = refused, _tool, _action, _opts), do: refused

  defp accepted(tool, notes),
    do:
      "default"
      |> plain(gettext_noop("{$who} would accept it."), who: who(tool))
      |> then(&Enum.join([&1 | notes], " "))

  defp refused(tool, why),
    do: plain("default", gettext_noop("{$who} would refuse it: {$why}"), who: who(tool), why: why)

  defp who(%{source: source}) when is_binary(source) and source != "", do: source
  defp who(%{name: name}), do: name

  defp only_saved(%Ash.Changeset{} = changeset, action),
    do: saved_rules(changeset.resource, action) ++ unique(changeset, action)

  defp only_saved(_input, _action),
    do: [gettext("Not checked: only running it can tell what it does.")]

  defp saved_rules(resource, action) do
    rules = Info.validations(resource, action.type) ++ Map.get(action, :changes, [])

    case Enum.any?(rules, &match?(%Validation{before_action?: true}, &1)) do
      true -> [gettext("Not checked: one of its rules runs only when it is saved.")]
      false -> []
    end
  end

  # The identities whose value this change writes, but for the one it writes over.
  defp unique(changeset, action) do
    over = Map.get(action, :upsert?, false) && Map.get(action, :upsert_identity)
    own = Info.primary_key(changeset.resource)

    names =
      for %{name: name, keys: keys} <- Info.identities(changeset.resource),
          name != over,
          written =
            Enum.filter(
              keys -- [Info.multitenancy_attribute(changeset.resource) | own],
              &Ash.Changeset.changing_attribute?(changeset, &1)
            ),
          written != [],
          uniq: true,
          do: written |> Enum.map(&(&1 |> to_string() |> String.replace("_", " "))) |> together()

    case names do
      [] ->
        []

      _some ->
        [
          plain(
            "default",
            gettext_noop(
              "Not checked: only saving can tell whether another one has the same {$fields}."
            ),
            fields: Enum.join(names, ", ")
          )
        ]
    end
  end

  defp together([one]), do: one

  defp together(many) do
    {head, [last]} = Enum.split(many, -1)
    plain("default", gettext_noop("{$head} and {$last}"), head: Enum.join(head, ", "), last: last)
  end
end
