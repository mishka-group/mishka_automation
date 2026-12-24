# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Project.Own do
  @moduledoc """
  A workflow belongs to a project, and a person's role in it says what they may do. What someone who
  may add a workflow to no project of the site is told: to make one when they may, else who can give
  them a role.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Project
  alias MishkaCmsCore.Accounts.AdminSite

  @doc "Whether `actor` may make a project on the site `site_id`: a master, or whoever holds the project area."
  @spec may_make?(map(), String.t() | nil) :: boolean()
  def may_make?(actor, site_id),
    do:
      AdminSite.master?(actor) or
        Ash.can?({Project, :create, %{name: "-"}}, actor, tenant: site_id)

  @doc "What `actor` is told on `site_id`, where they may add a workflow to no project."
  @spec missing(map(), String.t() | nil) :: String.t()
  def missing(actor, site_id) do
    case may_make?(actor, site_id) do
      true -> gettext("Make a project first: a workflow belongs to one.")
      false -> no_role()
    end
  end

  @doc "What a person who may make neither a workflow nor a project is told."
  @spec no_role() :: String.t()
  def no_role,
    do:
      gettext(
        "You have no role in a project of this site that lets you make a workflow. Someone who manages its projects can add you to one as an editor."
      )
end
