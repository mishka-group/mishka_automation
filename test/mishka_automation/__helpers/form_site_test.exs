# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.FormSiteTest do
  @moduledoc """
  A settings form with no table saves for one site: a site admin their own and no other, a master
  the site they name or every site.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.FormSite

  doctest MishkaAutomation.Helpers.FormSite

  test "a site admin saves for their own site, named or not, and never for another" do
    admin = %{site_id: "a"}

    assert FormSite.of(nil, admin) == {:ok, "a"}
    assert FormSite.of("a", admin) == {:ok, "a"}
    assert FormSite.of("b", admin) == :error
  end

  test "a master saves for every site with no tenant, or for the one they name" do
    master = %{site_id: nil}

    assert FormSite.of(nil, master) == {:ok, nil}
    assert FormSite.of("b", master) == {:ok, "b"}
  end
end
