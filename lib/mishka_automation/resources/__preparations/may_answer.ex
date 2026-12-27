# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.MayAnswer do
  @moduledoc """
  The deck of the Decisions page (#30) lists only the cards that wait for the person reading it,
  in the database: a filter on the Wait's `waits_for` calculation, the one rule of
  `MishkaAutomation.Decisions.Audience` the answer itself is checked against
  (`MishkaAutomation.Resources.Validations.MayAnswer`). Nobody signed in reads none.

  A site user reads only their own site's cards, and a master acting in a picked site only that
  site's, whatever tenant the read is given. A master on All sites reads every site's.

  With the read's `only_mine` argument, someone who reads more than the cards that name them
  (`reads_all?/1`) reads only those: the rule's `only_named`.
  """

  use Ash.Resource.Preparation

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @impl true
  def prepare(query, _opts, %{actor: %{id: id} = actor}) when is_binary(id) do
    %{person_id: person_id, person_site_id: site_id} = Audience.args(actor)
    reads_all = reads_all?(actor)
    only = Ash.Query.get_argument(query, :only_mine) == true and reads_all

    query = own_site(query, actor)

    waits =
      expr(
        waits_for(
          person_id: ^person_id,
          person_site_id: ^site_id,
          only_named: ^only,
          reads_all: ^reads_all
        )
      )

    case query.context[:by_address] do
      true ->
        Ash.Query.filter(
          query,
          ^waits or hub_lock(person_id: ^person_id, person_site_id: ^site_id) == :owner_first
        )

      _a_deck ->
        Ash.Query.filter(query, ^waits)
    end
  end

  def prepare(query, _opts, _context), do: Ash.Query.filter(query, false)

  @doc """
  What a read of one card by its address starts from (a preparation runs in `for_read`): with the cards nobody but their note's owner can do
  anything with (`MishkaAutomation.Decisions.Audience.unasked/0`), which stand in no deck but the
  owner's and say so to who opens a link to one.
  """
  @spec by_address() :: Ash.Query.t()
  def by_address, do: Ash.Query.set_context(MishkaAutomation.Wait, %{by_address: true})

  defp own_site(query, %{site_id: site_id}) when is_binary(site_id),
    do: Ash.Query.filter(query, site_id == ^site_id)

  defp own_site(query, _master), do: query

  @doc """
  Whether `actor` reads more cards than those that name them: a master, or a site user holding
  all of Automation (or a CMS wildcard covering it), as `MishkaAutomation.Decisions.Audience`
  says. The Decisions page offers such a person its "Assigned to me" switch (`only_mine`).
  """
  @spec reads_all?(map() | nil) :: boolean()
  def reads_all?(%{site_id: nil}), do: true

  def reads_all?(%{id: _id} = actor),
    do:
      AdminSite.master?(actor) or
        AccessPermissions.match?(actor, %{}, permissions: [Audience.reads_all_name()])

  def reads_all?(_nobody), do: false
end
