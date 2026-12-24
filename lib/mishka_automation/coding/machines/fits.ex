# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Fits do
  @moduledoc """
  What a machine may be: its agent is one this installation has, a runner's agent is one the runner
  can start, it takes at most 8 tasks at once (32 on the server runner), and it names at least one
  project, all of its own site (one count).

  `only: :unpaired` holds `:new_code` to a machine that waits for a pairing or was unpaired for
  good, and `only: :undo` holds `:undo_unpair` to one whose key is not ended yet.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Plugins, Project}

  @impl true
  def validate(%{data: machine}, [only: :unpaired], _context) do
    case machine do
      %{closed_at: %DateTime{}} -> :ok
      %{paired_at: nil, unpaired_at: nil} -> :ok
      _paired -> {:error, message: gettext("This machine is paired. Make a new key instead.")}
    end
  end

  def validate(%{data: machine}, [only: :undo], _context) do
    case machine do
      %{unpaired_at: %DateTime{}, closed_at: nil} -> :ok
      _ended -> {:error, message: gettext("Its key has ended. Pair it again with a new code.")}
    end
  end

  def validate(changeset, _opts, _context) do
    kind = Changeset.get_attribute(changeset, :kind)

    with :ok <- agent(changeset, kind),
         :ok <- at_once(Changeset.get_attribute(changeset, :at_once), kind),
         do: projects(changeset)
  end

  defp agent(changeset, kind) do
    key = Changeset.get_attribute(changeset, :agent)

    case {Changeset.changing_attribute?(changeset, :agent) or changeset.action_type == :create,
          Plugins.fetch(:coding_agents, key)} do
      {false, _any} -> :ok
      {true, {:ok, module}} -> started(module.info().ways, kind)
      {true, _unknown} -> {:error, field: :agent, message: gettext("Pick an agent of the list.")}
    end
  end

  defp started(ways, kind) do
    case kind == :mcp or :push in ways do
      true ->
        :ok

      false ->
        {:error, field: :agent, message: gettext("A runner does not start this agent yet.")}
    end
  end

  @doc "The most tasks a machine of `kind` takes at once."
  @spec most(atom()) :: pos_integer()
  def most(:server), do: 32
  def most(_kind), do: 8

  @doc "The one sentence that says how many tasks a machine may take at once, at most `most`."
  @spec at_once_text(pos_integer() | String.t()) :: String.t()
  def at_once_text(most), do: gettext("A whole number between 1 and {$most}.", most: most)

  defp at_once(count, kind) do
    case is_integer(count) and count in 1..most(kind)//1 do
      true ->
        :ok

      false ->
        {:error, field: :at_once, message: at_once_text(most(kind))}
    end
  end

  defp projects(changeset) do
    ids = changeset |> Changeset.get_attribute(:project_ids) |> List.wrap() |> Enum.uniq()
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    cond do
      not Changeset.changing_attribute?(changeset, :project_ids) and
          changeset.action_type == :update ->
        :ok

      ids == [] ->
        {:error, field: :project_ids, message: gettext("Pick at least one project.")}

      is_binary(site_id) and here(ids, site_id) == length(ids) ->
        :ok

      true ->
        {:error, field: :project_ids, message: gettext("Pick projects of this site.")}
    end
  end

  defp here(ids, site_id) do
    Project
    |> Ash.Query.filter(id in ^ids)
    |> Ash.count!(authorize?: false, tenant: site_id)
  end
end
