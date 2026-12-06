# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WildcardHoldersTest do
  @moduledoc """
  A held wildcard covers every name below it, so a permission list names only the areas: someone
  holding all of Automation still answers cards and reads signals, and someone holding another
  area is not asked to answer.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  setup do
    site = create_site!()
    %{site: site}
  end

  defp holder(names, site), do: create_user_with_permissions!(names, site_id: site.id)

  test "all of Automation is among the people a card may ask, through the area names", %{
    site: site
  } do
    areas = ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

    assert AccessPermissions.match?(
             holder(["admin:dashboard:automation:*"], site),
             %{},
             permissions: areas
           )

    refute AccessPermissions.match?(
             holder(["admin:dashboard:automation:run"], site),
             %{},
             permissions: areas
           )
  end

  test "all of Automation reads the site's signals through the settings names", %{site: site} do
    for wildcard <- ["admin:dashboard:automation:*", "admin:api:automation:*"] do
      assert {:ok, _signals} =
               Ash.read(MishkaAutomation.Signal, actor: holder([wildcard], site), tenant: site.id)
    end
  end
end
