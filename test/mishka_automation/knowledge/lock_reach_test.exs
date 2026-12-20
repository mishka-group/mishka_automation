# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.LockReachTest do
  @moduledoc """
  The reach tags of a CMS lock (`MishkaAutomation.Knowledge.Source.lock_reach/1`) meet a reader
  exactly when the CMS opens the lock for them: for any lock name and any name a reader holds,
  the held name's tag is among the lock's tags if and only if
  `MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2` says it covers the lock. So the filter
  before ranking keeps every record its reader may open, wildcards included.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Knowledge.Source
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  defp name(segment) do
    gen all(segments <- list_of(segment, min_length: 1, max_length: 4)) do
      Enum.join(segments, ":")
    end
  end

  property "a held name meets a lock's tags exactly when it covers the lock" do
    check all(
            lock <- name(member_of(~w(members read blog x))),
            held <- name(member_of(~w(members read blog x *)))
          ) do
      assert ("permission:" <> held) in Source.lock_reach([lock]) ==
               AccessPermissions.covers?(held, lock)
    end
  end

  test "no lock is public, and a lock of the API alone opens for nobody" do
    assert Source.lock_reach([]) == ["public"]
    assert Source.lock_reach(["admin:api:blog"]) == []
    assert "permission:*" in Source.lock_reach(["members:read", "admin:api:blog"])
  end
end
