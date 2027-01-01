# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PackCheckTest do
  @moduledoc """
  One check of a pack, set on a site (#420): on from a later profile, or only written down, with why. A
  security check takes two people, and so does a pack that holds one. That no agent or key may do either is in
  `MishkaAutomation.Hub.AgentActionsTest`.
  """
  # A card's answer is heard by a global hook.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{CheckPack, Scope, Wait}
  alias MishkaAutomation.Evals.{PackRule, Packs}

  setup :automation_site

  setup ctx do
    {:ok, pack} = Packs.row("content", ctx.admin)
    %{pack: pack}
  end

  defp set(ctx, params, action, actor),
    do: Scope.update(ctx.pack, action, params, actor || ctx.admin)

  defp set!(ctx, params, action \\ :set_check, actor \\ nil) do
    {:ok, pack} = set(ctx, params, action, actor)
    pack
  end

  defp check(ctx, id) do
    %{"content" => pack} = Packs.fetch(["content"], ctx.site.id)
    Enum.find(pack.checks, &(&1.id == id))
  end

  defp run_with(ctx, profile) do
    {checks, []} = Packs.expand([Packs.ref("content", profile)], ctx.site.id)
    Map.new(checks, &{&1["check"], &1["when_fails"]})
  end

  defp refused(ctx, params, action \\ :set_check, actor \\ nil) do
    {:error, error} = set(ctx, params, action, actor)
    unmarked(Exception.message(error))
  end

  defp second(ctx),
    do: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

  defp asks(ctx) do
    Wait
    |> Ash.Query.filter(purpose == :extension and state == :open)
    |> Ash.read!(opts(ctx))
  end

  test "a plugin's check is on from a later profile, with why, and its own again", ctx do
    assert %{"text.links" => "hold"} = run_with(ctx, "standard")

    set!(ctx, %{check_id: "text.links", from: :strict, reason: "Our drafts link to what comes."})
    refute Map.has_key?(run_with(ctx, "standard"), "text.links")
    assert %{"text.links" => "hold"} = run_with(ctx, "strict")

    assert %{from: :strict, own: %{from: :light}, set: %{"reason" => "Our drafts" <> _}} =
             check(ctx, "text.links")

    set!(ctx, %{check_id: "text.links", from: :own})
    assert %{"text.links" => "hold"} = run_with(ctx, "light")
    assert %{set: nil} = check(ctx, "text.links")
  end

  test "a check only writes down what it finds, and blocks again", ctx do
    set!(ctx, %{check_id: "text.links", when_fails: :note, reason: "It is too strict."})
    assert %{"text.links" => "note"} = run_with(ctx, "light")

    set!(ctx, %{check_id: "text.links", from: :strict, reason: "Later."})
    assert %{"text.links" => "note"} = run_with(ctx, "strict")

    set!(ctx, %{check_id: "text.links", when_fails: :own})
    assert %{"text.links" => "hold"} = run_with(ctx, "strict")
    refute Map.has_key?(run_with(ctx, "light"), "text.links")
  end

  test "why is asked for, and a check never does more than its pack brought it with", ctx do
    assert refused(ctx, %{check_id: "text.links", from: :strict}) =~ "Say why"
    given = %{check_id: "text.spelling", from: :light, reason: "Sooner."}
    assert refused(ctx, given) =~ "in its pack already"
    assert refused(ctx, %{check_id: "gone", from: :strict, reason: "x"}) =~ "not in the pack"
  end

  test "a check of code is on from a later profile, and is never only written down", ctx do
    {:ok, elixir} = Packs.row("elixir", ctx.admin)
    ctx = %{ctx | pack: elixir}
    given = %{check_id: "test", when_fails: :note, reason: "Slow."}
    assert refused(ctx, given) =~ "can't be only written down"

    set!(ctx, %{check_id: "test", from: :strict, reason: "Slow."})
    refute "test" in Packs.placed([Packs.ref("elixir", "standard")], ctx.site.id)
    assert "test" in Packs.placed([Packs.ref("elixir", "strict")], ctx.site.id)
  end

  test "a check that leaves its pack takes what was set on it along", ctx do
    added = %{check: "text.links", name: "Links again", from: "light"}
    {:ok, pack} = Scope.update(ctx.pack, :add_check, %{check: added}, ctx.admin)
    [%{"id" => id}] = pack.checks
    set!(ctx, %{check_id: id, from: :strict, reason: "Later."})
    {:ok, pack} = Scope.update(ctx.pack, :remove_check, %{check_id: id}, ctx.admin)
    assert pack.overrides == %{}
  end

  describe "a security check" do
    @weaker %{check_id: "text.secrets", when_fails: :note, reason: "Sample keys in our docs."}

    test "gets no weaker by one person, a master too", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      for params <- [@weaker, %{check_id: "text.secrets", from: :strict, reason: "Later."}],
          actor <- [ctx.admin, master] do
        assert refused(ctx, params, :set_check, actor) =~ "one person can't make it weaker"
      end

      assert %{"text.secrets" => "hold"} = run_with(ctx, "light")
    end

    test "gets weaker once a second person agrees, never the one who asked", ctx do
      set!(ctx, @weaker, :ask_check)
      assert %{"text.secrets" => "hold"} = run_with(ctx, "light")
      assert %{set: %{"asked" => %{"reason" => "Sample keys" <> _}}} = check(ctx, "text.secrets")

      [card] = asks(ctx)
      assert unmarked(card.decision["prompt"]) =~ "would only write down what it finds"
      assert refused(ctx, @weaker, :ask_check, second(ctx)) =~ "asked about this check already"

      yes = %{"answer" => "approved"}
      assert {:error, error} = MishkaAutomation.answer_wait(card, yes, opts(ctx))
      assert unmarked(Exception.message(error)) =~ "a second person answers it"
      assert %{"text.secrets" => "hold"} = run_with(ctx, "light")

      MishkaAutomation.answer_wait!(card, yes, actor: second(ctx), tenant: ctx.site.id)
      assert %{"text.secrets" => "note"} = run_with(ctx, "light")
      assert %{set: %{"agreed_by" => "" <> _name} = set} = check(ctx, "text.secrets")
      refute Map.has_key?(set, "asked")

      # Blocking again is one person's own.
      set!(ctx, %{check_id: "text.secrets", when_fails: :own})
      assert %{"text.secrets" => "hold"} = run_with(ctx, "light")
    end

    test "stays as it is when the second person says no, or the question is taken back", ctx do
      set!(ctx, @weaker, :ask_check)
      [card] = asks(ctx)
      no = %{"answer" => "rejected", "note" => "They are real."}
      MishkaAutomation.answer_wait!(card, no, actor: second(ctx), tenant: ctx.site.id)
      assert %{set: nil, when_fails: "hold"} = check(ctx, "text.secrets")

      set!(ctx, @weaker, :ask_check)
      assert [_card] = asks(ctx)
      set!(ctx, %{check_id: "text.secrets"})
      assert asks(ctx) == []
      assert %{set: nil, when_fails: "hold"} = check(ctx, "text.secrets")
    end

    test "nobody asks a second person for what one may do", ctx do
      given = %{check_id: "text.links", from: :strict, reason: "Later."}
      assert refused(ctx, given, :ask_check) =~ "No second person is needed"
    end

    test "its answer is the card's alone: nobody calls it", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               set(ctx, %{check_id: "text.secrets", yes: true}, :check_agreed, nil)
    end
  end

  describe "a pack that holds a security check" do
    @off %{reason: "We move to another one."}

    defp off?(ctx), do: Packs.fetch(["content"], ctx.site.id)["content"].off != nil

    test "is not switched off by one person, a master too", ctx do
      for actor <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
        assert refused(ctx, @off, :switch_off, actor) =~ "one person can't switch it off"
      end

      refute off?(ctx)
    end

    test "is off once a second person agrees, never the one who asked, and on by one", ctx do
      set!(ctx, @off, :ask_switch_off)
      refute off?(ctx)

      [card] = asks(ctx)
      assert unmarked(card.decision["prompt"]) =~ "It holds security checks"
      assert refused(ctx, @off, :ask_switch_off, second(ctx)) =~ "asked about this pack already"

      yes = %{"answer" => "approved"}
      assert {:error, _not_their_own} = MishkaAutomation.answer_wait(card, yes, opts(ctx))
      refute off?(ctx)

      MishkaAutomation.answer_wait!(card, yes, actor: second(ctx), tenant: ctx.site.id)
      assert %{"content" => pack} = Packs.fetch(["content"], ctx.site.id)
      assert %{row: %{off_reason: "We move to another one.", overrides: none}} = pack
      assert off?(ctx) and none == %{}
      assert refused(ctx, @off, :ask_switch_off) =~ "switched off already"

      set!(ctx, %{}, :switch_on)
      refute off?(ctx)
    end

    test "stays on when the second person says no, or the question is taken back", ctx do
      set!(ctx, @off, :ask_switch_off)
      [card] = asks(ctx)
      no = %{"answer" => "rejected", "note" => "Keep it."}
      MishkaAutomation.answer_wait!(card, no, actor: second(ctx), tenant: ctx.site.id)
      refute off?(ctx)

      set!(ctx, @off, :ask_switch_off)
      assert %{overrides: %{} = none} = set!(ctx, %{}, :switch_on)
      assert {none, asks(ctx)} == {%{}, []}
    end

    test "a site's own pack follows it, and one without such a check does not", ctx do
      {:ok, made} = Scope.create(CheckPack, :make, %{name: "Ours"}, ctx.admin, ctx.site.id)
      ctx = %{ctx | pack: made}
      assert refused(ctx, @off, :ask_switch_off) =~ "No second person is needed"

      set!(ctx, %{check: %{check: "text.secrets", name: "Keys", from: "light"}}, :add_check)
      assert refused(ctx, @off, :switch_off) =~ "one person can't switch it off"
    end

    test "a security check a person added leaves it with a second person's yes alone", ctx do
      added = %{check: %{check: "text.secrets", name: "Keys", from: "light"}}
      %{checks: [%{"id" => id, "security" => true}]} = set!(ctx, added, :add_check)
      given = %{check_id: id, reason: "It is asked twice."}

      assert refused(ctx, %{check_id: id}, :remove_check) =~ "one person can't make it weaker"
      asked = set!(ctx, given, :ask_remove_check)
      assert refused(ctx, given, :ask_remove_check) =~ "asked about this check already"
      assert check(ctx, id)

      # Taken back, as any question about a check.
      set!(ctx, %{check_id: id})
      assert {asked.overrides != %{}, asks(ctx)} == {true, []}

      set!(ctx, given, :ask_remove_check)
      [card] = asks(ctx)
      assert unmarked(card.decision["prompt"]) =~ "\"Keys\" would leave the pack"
      yes = %{"answer" => "approved"}
      MishkaAutomation.answer_wait!(card, yes, actor: second(ctx), tenant: ctx.site.id)
      refute check(ctx, id)
      assert {:ok, %{checks: [], overrides: none}} = Packs.row("content", ctx.admin)
      assert none == %{}
    end

    test "a check whose plugin is gone is of security as long as it was", ctx do
      gone = %{"id" => "a1", "check" => "gone.keys", "name" => "Keys", "security" => true}
      assert PackRule.two_people?(Packs.of_row(%{ctx.pack | checks: [gone]}))

      {:ok, made} = Scope.create(CheckPack, :make, %{name: "Ours"}, ctx.admin, ctx.site.id)
      refute PackRule.two_people?(Packs.of_row(made))
      assert PackRule.two_people?(Packs.of_row(%{made | checks: [gone]}))
    end

    test "only the steps whose packs differ are read, and what they no longer run is said", ctx do
      steps = &%{"steps" => [%{"id" => "write", "checks" => &1}, %{"id" => "ask"}]}
      lost = &PackRule.lost(steps.(&1), steps.(&2), ctx.site.id)
      strict = Packs.ref("content", "strict")

      assert {[%{step: "write", pack: pack, checks: [_secrets]}], [_one]} =
               queries(fn -> lost.([strict], []) end)

      assert unmarked(pack) == "Content"
      assert {[], []} = queries(fn -> lost.([strict], [strict]) end)
      assert {[], []} = queries(fn -> lost.([%{"check" => "text.links"}], []) end)
      assert lost.([strict], [%{"check" => "text.secrets"}]) == []
      assert lost.([], [strict]) == []
      assert PackRule.lost(nil, steps.([]), ctx.site.id) == []
    end
  end
end
