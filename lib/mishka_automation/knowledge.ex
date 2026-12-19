# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge do
  @moduledoc """
  Knowledge: memories of notes that people, agents and workflows read and write, each as its
  memory and scope allow (`docs/knowledge.md`, ADR 0037, plan #228).

  The rows:

    * `MishkaAutomation.KnowledgeMemory`: a shelf of notes, shared with the site, of one
      project, or one person's;
    * `MishkaAutomation.KnowledgeNote`: one note, with its scope inside the memory and its life
      (fresh, waiting for a person, old, archived);
    * `MishkaAutomation.KnowledgeNoteVersion`: every version of a note's text.

  Who reads what is one rule, in the resources themselves
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`). Where another extension takes part:
  `MishkaAutomation.Knowledge.BeforeSave` (`"knowledge:note:before_save"`).

  The functions here are the three memories every site has, each made once.
  """

  alias MishkaAutomation.KnowledgeMemory

  require Logger

  @doc """
  The Site memory of `site_id`, made the first time it is asked for: Automation's install asks
  (`MishkaAutomation.Provision`). A second call answers the same row.
  """
  @spec site_memory(String.t()) :: {:ok, KnowledgeMemory.t()} | {:error, term()}
  def site_memory(site_id) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:provision, %{}, tenant: site_id)
    |> Ash.create()
    |> logged(site_id)
  end

  @doc """
  The notebook of `actor` on their site (or on `site_id`, for a master), made the first time
  they keep a note of their own. A second call answers the same row.
  """
  @spec notebook(map(), String.t() | nil) :: {:ok, KnowledgeMemory.t()} | {:error, term()}
  def notebook(actor, site_id \\ nil) do
    KnowledgeMemory
    |> Ash.Changeset.for_create(:notebook, %{}, actor: actor, tenant: site_id || actor.site_id)
    |> Ash.create()
  end

  defp logged({:ok, _memory} = done, _site_id), do: done

  defp logged({:error, error} = failed, site_id) do
    Logger.warning(
      "[mishka_automation] the Site memory of #{site_id} was not made: #{Exception.message(Ash.Error.to_error_class(error))}"
    )

    failed
  end
end
