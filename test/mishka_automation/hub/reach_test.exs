# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ReachTest do
  @moduledoc """
  What a caller certainly cannot run, read from an action's policies with no query (#201,
  ADR 0030): refused only when a policy that surely applies surely forbids.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.Reach
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.Redirect

  setup do
    %{site: create_site!()}
  end

  test "a site user without the area is refused, one with it and a master are not", %{site: site} do
    plan = Reach.plan(Redirect, :create)

    blog = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: site.id)

    redirects =
      create_user_with_permissions!(["admin:dashboard:runtime:redirect"], site_id: site.id)

    master = create_user_with_permissions!(["*"], [])

    assert {true, []} = queries(fn -> Reach.refused?(plan, blog) end)
    refute Reach.refused?(plan, redirects)
    refute Reach.refused?(plan, master)
  end

  test "a read the surface may open is not refused to staff of another area", %{site: site} do
    blog = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: site.id)

    refute Reach.refused?(Reach.plan(Redirect, :read), blog)
  end

  test "an action another way in lets the sign-in library or a job run is refused who may not", %{
    site: site
  } do
    blog = create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: site.id)
    accounts = create_user_with_permissions!(["admin:dashboard:user"], site_id: site.id)
    master = create_user_with_permissions!(["*"], [])

    plan = Reach.plan(User, :users)
    assert Reach.refused?(plan, blog)
    refute Reach.refused?(plan, accounts)
    refute Reach.refused?(plan, master)
  end

  test "an action it cannot tell about, or none, is never refused" do
    refute Reach.refused?(Reach.plan(Redirect, :no_such_action), nil)
    refute Reach.refused?(nil, nil)
  end
end
