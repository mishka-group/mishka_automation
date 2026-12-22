# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DecisionsPartsTest do
  @moduledoc "The Decisions page's own tabs keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomationWeb.Decisions.Parts,
    page: "automation.decisions",
    kind: :tab,
    own: true,
    record: %{waiting: 2, answered: 5, expired: 1}

  import MishkaCmsCore.Test.Text
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Decisions.Parts

  test "an answer by someone not named starts its sentence in capitals" do
    card = %{
      answer_kind: :approved,
      answered_by_id: "master",
      answered_by: %{name: "A master"},
      answered_at: DateTime.utc_now(),
      answer: nil
    }

    html =
      render_component(&MishkaAutomationWeb.Decisions.Parts.result_box/1,
        card: card,
        me: "site-admin"
      )

    assert unmarked(html) =~ "A master approved it just now"
  end

  test "the words of an answer are the reader's own, or named by who wrote them" do
    card = %{
      answer_kind: :approved,
      answered_by_id: "lena",
      answered_by: %{name: "Lena"},
      answered_at: DateTime.utc_now(),
      answer: %{"note" => "Good to go."}
    }

    words = fn card, me ->
      html = render_component(&Parts.result_box/1, card: card, me: me)

      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=result-words]")
      |> LazyHTML.text()
      |> unmarked()
    end

    assert words.(card, "lena") == ~s(Your words: "Good to go.".)
    assert words.(card, "omar") == ~s(Lena wrote: "Good to go.".)
    assert words.(%{card | answered_by: %{name: "A master"}}, "omar") =~ "A master wrote:"
    assert words.(%{card | answered_by: nil}, "omar") =~ "Someone wrote:"
  end

  test "a run that stopped short names the first steps that did not run, then their number" do
    ids = for n <- 1..15, do: "s#{n}"

    card = %{
      state: :answered,
      decision: %{"next" => [%{"id" => "s1", "group" => "a", "text" => "s1"}]},
      run_state: :warned,
      run_reached: ["s1"],
      run_stopped_short: %{
        "from" => "s1",
        "steps" => Enum.map(ids, &%{"id" => &1, "name" => &1}),
        "edges" => Enum.zip_with(ids, tl(ids), &%{"from" => &1, "to" => &2})
      }
    }

    assert [{%{"id" => "s1"}, true} | left] = Parts.next_steps(card)
    assert Enum.all?(left, &match?({_step, false}, &1))

    said = for {%{"text" => text}, false} <- left, do: unmarked(text)
    assert said == Enum.map(2..13, &"s#{&1}") ++ ["2 more"]

    assert [_one] = Parts.next_steps(%{card | run_stopped_short: nil})
  end

  describe "the states of a card" do
    test "every state has its own tone, its own icon and its label" do
      entries = [
        Parts.waiting_entry(),
        Parts.answer_entry(:approved),
        Parts.answer_entry(:answered),
        Parts.answer_entry(:changes),
        Parts.answer_entry(:rejected),
        Parts.expired_entry()
      ]

      assert Enum.all?(entries, &(&1.label != "" and is_binary(&1.icon) and is_atom(&1.tone)))

      assert Enum.map(entries, & &1.tone) == [:warn, :ok, :ok, :info, :bad, :mute]
      assert Parts.answer_entry(nil) == Parts.expired_entry()
      assert Parts.answer_entry(:approved).icon == Parts.answer_entry(:answered).icon
    end

    test "a state's square, its pill and its box read the same tone" do
      for kind <- [:approved, :changes, :rejected] do
        entry = Parts.answer_entry(kind)

        pill = render_component(&Parts.tag/1, entry: entry)
        assert pill =~ entry.bg and pill =~ entry.fg

        square = render_component(&Parts.state_square/1, entry: Parts.settled_tone(kind))
        assert square =~ "data-tone=\"#{entry.tone}\""
        assert square =~ Parts.settled_tone(kind).soft
        assert square =~ "place-items-center"
      end
    end

    test "an icon is centred in its square at every size, not set by the animation class" do
      for size <- [:sm, :md, :lg], lively <- [true, false] do
        html =
          render_component(&Parts.state_square/1,
            entry: Parts.answer_entry(:approved),
            size: size,
            lively: lively
          )

        assert html =~ "grid flex-none place-items-center"
        refute html =~ ~r/class="[^"]*mk-tick[^"]*"[^>]*data-testid/
        refute html =~ "mk-tick"
        assert html =~ "mk-pop" == lively
      end
    end

    test "the pane with no card is grey with an inbox, green with a check only after the last card" do
      assert %{tone: :mute, icon: "inbox"} = Parts.none_entry(nil)
      assert %{tone: :mute, icon: "inbox"} = Parts.none_entry(%{id: "a card"})
      assert %{tone: :ok, icon: "checkc"} = Parts.none_entry(:empty)
    end

    test "an approved card says the state its run is in now" do
      card = %{
        answer_kind: :approved,
        answered_by_id: "me",
        answered_by: nil,
        answered_at: DateTime.utc_now(),
        answer: nil,
        decision: nil
      }

      for {more, words} <- [
            {%{run_state: :running}, "The run is going on"},
            {%{run_state: :waiting}, "waits now"},
            {%{run_state: :succeeded}, "went on and finished"},
            {%{run_state: :failed}, "went on and failed later"},
            {%{run_state: :cancelled}, "was stopped later"},
            {%{run_state: nil, purpose: :hub}, "may make the call"}
          ] do
        html = render_component(&Parts.result_box/1, card: Map.merge(card, more), me: "me")
        assert html =~ words
      end
    end

    test "the box of an answer takes the tone of that answer" do
      for {kind, tone} <- [approved: "ok", changes: "info", rejected: "bad"] do
        html =
          render_component(&Parts.result_box/1,
            card: %{
              answer_kind: kind,
              answered_by_id: "master",
              answered_by: %{name: "A master"},
              answered_at: DateTime.utc_now(),
              answer: nil,
              decision: nil
            },
            me: "someone-else"
          )

        assert html =~ "data-tone=\"#{tone}\""
      end
    end
  end
end
