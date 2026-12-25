# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.SecondBrainRecordedTest do
  @moduledoc """
  The three "Second brain" templates (#317) once each on a real model, OpenCode Go's
  `deepseek-v4.1-flash`, on ordinary texts written for this test: the news page of a shop that
  changes its delivery prices, the talk of a weekly shop meeting with a proposal nobody took and a
  task nobody has, three meetings written by others, and a question that two of three notes answer. The three meetings are cases of the workflow's eval suite
  too (#330), on the same recordings. The tests hold what makes each
  result worth keeping: the numbers are the page's, a proposal is no decision, two things said are
  linked only when a speaker linked them, and an answer names its sources.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/second_brain_*.json` with no key and
  no network; a recording run (`mix mishka_automation.ai.record`) writes them again, one call a
  test, and stops at $0.05.
  """
  # Recording runs share one budget of real calls; the net's stub is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.SecondBrain
  import MishkaAutomation.Test.UrlToDraft, only: [page!: 1, url: 0]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, AIStandIn, Evals, GoGateway, KnowledgePageCase}

  @fixtures "test/fixtures/ai/opencode_go/openai_chat"
  @model "deepseek-v4.1-flash"
  @page """
  <!doctype html>
  <html lang="en">
  <head><title>Delivery gets cheaper from 1 March | Northlight Home</title></head>
  <body>
  <nav><a href="/">Home</a> <a href="/lamps">Lamps</a> <a href="/news">News</a></nav>
  <main>
  <h1>Delivery gets cheaper from 1 March</h1>
  <p>Many of you told us that delivery costs too much for a small order. From 1 March a parcel
  costs 3.90 euros instead of 5.90, and orders over 60 euros are delivered free. Until now that
  started at 90 euros.</p>
  <h2>What changes</h2>
  <ul>
  <li>A parcel is with you in two working days. Before, it took up to four.</li>
  <li>Large lamps still go by freight. That stays at 29 euros, and we call you to set the day.</li>
  <li>You can pick up an order at our shop in Bergen for free, from the next morning.</li>
  </ul>
  <h2>What stays the same</h2>
  <p>You have 30 days to send something back. You pay the parcel back yourself, unless the item
  came broken. Then write to us with a photo and we send a label.</p>
  <p>The new prices hold for Norway, Sweden and Denmark. For other countries nothing changes.</p>
  </main>
  <aside>Subscribe to our newsletter and get 10% off your first order!</aside>
  <footer>Northlight Home, a shop made up for a test. We use cookies.</footer>
  </body>
  </html>
  """
  @talk """
  Mara: Morning. Three things today: the spring catalogue, the returns, and the shop window.
  Jonas: The catalogue is done, but the photos of the two new lamps are missing.
  Mara: When do we get them?
  Jonas: The photographer said Wednesday. I'll put them in on Thursday.
  Mara: Good. Then it goes to the printer on Friday the 14th. Everybody fine with that?
  Priya: Fine.
  Jonas: Yes.
  Priya: Returns. We had eleven last week, seven of them the Fjord lamp, always the same loose switch.
  Mara: Should we stop selling it?
  Jonas: I'd say so.
  Priya: I'd rather ask the maker first. It may be one bad batch. I can write to them today.
  Mara: Okay, let's do it Priya's way. We keep selling it until they answer. But what do we tell people who already have one?
  Jonas: No idea. A free repair, maybe?
  Mara: Let's think about it when we know what the maker says.
  Mara: The window. Somebody has to change it before Easter.
  Jonas: I can't, I'm away that week.
  Priya: We'll find someone.
  Mara: All right. Thanks, everyone.
  """

  # The words that join two things as cause and effect, in the languages of the meetings.
  @links ~r/\b(because|since|due to|thanks to|therefore|as a result|so that|weil|wegen|aufgrund|deshalb|damit)\b/iu
  @lists ["Decisions", "Open questions", "Who does what"]

  # The lists of the note made of the meeting `file` (`test/fixtures/meetings`: a tester's, and two
  # a model wrote when asked for nothing but a transcript). Its decisions hold no reason, and it
  # names no number and no person that was not in what was said.
  defp noted!(ctx, file) do
    said = File.read!("test/fixtures/meetings/#{file}.txt")
    run = run!(ctx, made!(ctx, "meeting_notes"), %{"text" => said})
    assert [{note, text}] = kept(run)
    [decisions, questions, tasks] = Enum.map(@lists, &listed(text, &1))

    for decision <- decisions, do: refute(decision =~ @links, decision)
    for number <- numbers(note.title <> text), do: assert(number in numbers(said), number)
    who = ~r/^(Nobody yet|Noch niemand|#{people(said)}): /u
    for task <- tasks, do: assert(task =~ who, task)

    %{decisions: decisions, questions: questions, tasks: tasks}
  end

  defp listed(text, title) do
    case Regex.run(~r/## #{title}\n\n((?:- .*\n?)+)/u, text) do
      [_all, lines] -> ~r/^- (.*)$/mu |> Regex.scan(lines) |> Enum.map(&List.last/1)
      nil -> []
    end
  end

  defp numbers(text), do: ~r/\d+/ |> Regex.scan(text) |> List.flatten()

  # The first names a transcript has before a colon, or in front of "will" when nobody spoke.
  defp people(said) do
    ~r/(?:^|\. )(\p{Lu}\p{L}+)(?::| will )/mu
    |> Regex.scan(said)
    |> Enum.map_join("|", &List.last/1)
  end

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :set_req_test_to_shared

  setup ctx do
    plug_in("automation:models", GoGateway.Models)

    admin =
      create_user_with_permissions!(
        KnowledgePageCase.admin_permissions() ++ ["admin:dashboard:automation:*"],
        site_id: ctx.site.id
      )

    base = [actor: admin, tenant: ctx.site.id]
    create_project!(%{name: "Shop"}, base)
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    stand_in =
      AI.stand_in!([
        AI.recorded(
          "OPENCODE_OPENAI_BASE_URL",
          "OPENCODE_API_KEY",
          Path.join(@fixtures, "second_brain_#{ctx.call}.json")
        )
      ])

    %{models: models} =
      AI.provider!(
        stand_in,
        [
          kind: "test.opencode_go",
          wire: :openai_chat,
          keys: [key],
          models: [@model],
          prices: %{@model => {"0.20", "0.80"}},
          session_header: "x-opencode-session",
          fallback: false,
          effort: :low
        ] ++ base
      )

    [job: "fast_cheap", model_id: models[@model].id, effort: :low]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()

    %{admin: admin, stand_in: stand_in}
  end

  @tag call: "article"
  test "a page of delivery prices becomes a note with its numbers and nothing of its menu", ctx do
    page!(@page)
    run = run!(ctx, made!(ctx, "save_article"), %{"url" => url()})

    assert [{note, text}] = kept(run)
    all = Enum.join([note.title, note.summary, text], "\n")
    for said <- ["3.90", "60 euros", "1 March", "30 days"], do: assert(all =~ said)
    for left <- ["cookie", "newsletter", "10%"], do: refute(all =~ left)
    refute note.summary =~ ~r/^(The|This) (page|article)/
    assert length(note.tags) in 2..5
    assert text =~ "\n- "
  end

  @tag call: "meeting"
  test "a talk becomes its decisions, its open questions and who does what", ctx do
    run = run!(ctx, made!(ctx, "meeting_notes"), %{"text" => @talk})

    assert [{note, text}] = kept(run)
    refute note.title =~ ~r/meeting|notes/i
    assert length(note.tags) in 2..5

    assert [_summary, decisions, questions, tasks] =
             String.split(text, ~r/\n\n## (?:Decisions|Open questions|Who does what)\n\n/)

    assert decisions =~ "Friday"
    refute decisions =~ "free repair"
    refute decisions =~ ~r/stop selling/i
    refute decisions =~ @links
    assert questions =~ "?"
    assert tasks =~ ~r/- Jonas: .*photo/
    assert tasks =~ ~r/- Priya: .*maker/
    assert tasks =~ ~r/- Nobody yet: .*window/
  end

  describe "three meetings nobody wrote for the step, where facts stand beside decisions" do
    @tag call: "meeting_bakery"
    test "the bakery's", ctx do
      noted = noted!(ctx, "bakery")

      assert noted.decisions == [
               "We change flour supplier to Hill Mill from the 5th of January.",
               "The quince tart stays on the menu until March."
             ]

      assert noted.questions == [
               "Should we open on Mondays?",
               "Who repairs the back oven door?"
             ]

      assert [bo, cy, nobody] = noted.tasks
      assert bo =~ ~r/^Bo: .*Hill Mill on Thursday.*200 kilos/
      assert cy =~ ~r/^Cy: .*price board before Saturday/
      assert nobody =~ ~r/^Nobody yet: .*cafe/
    end

    @tag call: "meeting_museum"
    test "the museum's", ctx do
      noted = noted!(ctx, "museum")

      assert noted.questions == [], "every question of this meeting was answered"
      assert Enum.any?(noted.decisions, &(&1 =~ "potluck"))
      assert Enum.any?(noted.decisions, &(&1 =~ ~r/dehumidifier Thursday morning/))
      refute Enum.any?(noted.decisions, &(&1 =~ ~r/dollar|afford/))
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Priya: .*reading level.*tomorrow/))
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Lena: .*sign-up sheet.*today/))
    end

    @tag call: "meeting_club"
    test "the club's", ctx do
      noted = noted!(ctx, "club_de")

      assert Enum.any?(noted.decisions, &(&1 =~ ~r/Sommerfest bleibt offen/))
      refute Enum.any?(noted.decisions, &(&1 =~ "15. Juni")), "a proposal is no decision"
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Erik: .*Eltern.*Mittwoch/))
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Cem: .*bremsschuhe.*Freitag/i))
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Doris: .*Versicherung.*heute/))
      assert Enum.any?(noted.tasks, &(&1 =~ ~r/^Noch niemand: .*Website/))
    end
  end

  describe "the same meetings as cases of the workflow's own suite" do
    @links_named ["because", "since", "so that", "weil", "wegen", "damit"]
    @decisions "steps.lines.output.decisions"
    @tasks "steps.lines.output.tasks"

    for {file, call, rules} <- [
          {"bakery", "meeting_bakery",
           [
             {@decisions, ["Hill Mill", "until March"]},
             {@tasks, ["Bo:", "Cy:", "Nobody yet:"]}
           ]},
          {"museum", "meeting_museum",
           [{@decisions, ["potluck", "dehumidifier"]}, {@tasks, ["Priya:", "Lena:"]}]},
          {"club_de", "meeting_club",
           [
             {@decisions, ["Sommerfest"]},
             {@tasks, ["Erik:", "Cem:", "Doris:", "Noch niemand:"]}
           ]}
        ] do
      @tag call: call
      test "#{file}: its people and its decisions are there, no reason is made up, and no note is kept",
           ctx do
        workflow = made!(ctx, "meeting_notes")
        suite = Evals.workflow_suite!(workflow, ctx.admin, tries: 1, cap: nil)
        said = File.read!("test/fixtures/meetings/#{unquote(file)}.txt")

        Evals.example!(suite, unquote(file),
          input: %{"start" => %{"text" => said}},
          expect:
            [
              {"rule.holds_none", %{path: @decisions, texts: @links_named}, must: true},
              {"rule.shape", %{step: "facts"}, must: true}
            ] ++
              for(
                {path, texts} <- unquote(Macro.escape(rules)),
                do: {"rule.holds", %{path: path, texts: texts}}
              )
        )

        run = Evals.try!(suite, ctx.admin)
        Evals.assert_example(run, unquote(file), state: :pass)

        assert [%{kind: :eval, tokens_in: fresh, cache_read: cached}] =
                 Ash.read!(MishkaAutomation.Usage, tenant: ctx.site.id, authorize?: false)

        assert fresh + cached > 500

        assert Ash.read!(MishkaAutomation.KnowledgeNote, tenant: ctx.site.id, authorize?: false) ==
                 []
      end
    end
  end

  @tag call: "answer"
  test "a question is answered from the notes that hold it, each sentence with its source", ctx do
    for {title, text} <- [
          {"Delivery prices from 1 March",
           "A parcel costs 3.90 euros. Orders over 60 euros are delivered free. Large lamps go by freight for 29 euros."},
          {"Returns",
           "A customer has 30 days to send something back and pays the parcel. When the item came broken, we send a label."},
          {"Shop window", "The window is changed before Easter, before summer and in November."}
        ],
        do: note!(ctx, title: title, text: text, actor: ctx.admin)

    MishkaAutomation.Test.Knowledge.index!(ctx.site)

    question =
      "A customer's order of 75 euros came broken. What did its delivery cost, and who pays to send the parcel back?"

    run = run!(ctx, made!(ctx, "ask_notes"), %{"question" => question})

    assert %{"answer" => answer, "cited" => cited} = output(run, "answer")
    assert answer =~ ~r/free/i
    assert answer =~ ~r/label/i

    assert Enum.sort(Enum.map(cited, & &1["title"])) == [
             "Delivery prices from 1 March",
             "Returns"
           ]
  end
end
