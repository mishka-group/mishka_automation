# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HelpersTest do
  @moduledoc """
  What the changes share: a card's end and reminder times, the refusal of a level answer and
  whether a person asks inside their own site.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Resources.Changes.Helpers

  doctest MishkaAutomation.Resources.Changes.Helpers

  @now ~U[2026-12-09 10:00:00Z]

  describe "earliest/2" do
    test "with no limit the time stays" do
      assert Helpers.earliest(@now, nil) == @now
    end

    test "a limit before the time wins" do
      assert Helpers.earliest(@now, ~U[2026-12-09 09:00:00Z]) == ~U[2026-12-09 09:00:00Z]
    end

    test "a limit after the time, or the same one, leaves the time" do
      assert Helpers.earliest(@now, ~U[2026-12-09 11:00:00Z]) == @now
      assert Helpers.earliest(@now, @now) == @now
    end
  end

  describe "remind_at/2" do
    test "no reminder asked gives nil" do
      assert Helpers.remind_at(@now, %{remind_after: 0}) == nil
    end

    test "a reminder is due that many minutes after now" do
      assert Helpers.remind_at(@now, %{remind_after: 90}) == ~U[2026-12-09 11:30:00Z]
    end
  end

  describe "refuse_answer/1" do
    test "is an error on the answer with the sentence" do
      assert {:error, %Ash.Error.Changes.InvalidAttribute{field: :answer, message: "No."}} =
               Helpers.refuse_answer("No.")
    end
  end

  describe "own_site?/2" do
    test "nobody asks in no site" do
      refute Helpers.own_site?(nil, "site-1")
    end

    test "a master asks in every site, tenant or none" do
      assert Helpers.own_site?(%{site_id: nil}, "site-1")
      assert Helpers.own_site?(%{site_id: nil}, nil)
    end

    test "a site's person asks in their own site only" do
      assert Helpers.own_site?(%{site_id: "site-1"}, "site-1")
      refute Helpers.own_site?(%{site_id: "site-1"}, "site-2")
      refute Helpers.own_site?(%{site_id: "site-1"}, nil)
    end
  end
end
