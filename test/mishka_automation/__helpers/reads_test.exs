# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.ReadsTest do
  @moduledoc """
  A page reads as the person asking in their own site, and a failed count reads as no counts.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.Reads

  doctest MishkaAutomation.Helpers.Reads

  describe "reader/1" do
    test "a site user reads as themselves in their site" do
      user = %{id: 1, site_id: "site-1"}

      assert Reads.reader(user) == [actor: user, tenant: "site-1"]
    end

    test "a master (no site) reads with no tenant" do
      master = %{id: 2, site_id: nil}

      assert Reads.reader(master) == [actor: master, tenant: nil]
    end
  end

  describe "counted/1" do
    test "an ok read gives its counts" do
      assert Reads.counted({:ok, %{total: 3}}) == %{total: 3}
    end

    test "a failed read gives no counts" do
      assert Reads.counted({:error, :boom}) == %{}
    end
  end
end
