# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.RiskyCards do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomationWeb.DecisionsPageTest.Refund]}}
end

defmodule MishkaAutomation.Test.DecisionPanels do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.decisions", kind: :panel, parts: parts} = data) do
    panel = %{key: "test_extension.notes", label: "Notes", order: 50, render: {__MODULE__, :draw}}
    {:reply, %{data | parts: parts ++ [panel]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: ~H(<p data-testid="card-notes">{@record.title}</p>)
end

defmodule MishkaAutomationWeb.DecisionsPageTest do
  @moduledoc """
  The Decisions page (#30): the deck and the chosen card, the answers and their refusals, the tabs
  and their empty texts, a card that arrives live, and what a person who may not answer sees.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node; the engine's Jido processes
  # share the sandbox; two tests register plugins on global events.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Knowledge, only: [note!: 2]
  import MishkaAutomation.Test.Spend, only: [budget!: 2]
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Spend.CapCard
  alias MishkaAutomation.Test.{AI, Leaving}
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Decisions.{Press, ToolKey}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, PageParts}

  defmodule Refund do
    use MishkaAutomation.CardClass,
      key: "test.refund",
      label: "Refund",
      summary: "Money goes back.",
      tone: :rose,
      confirm: %{title: "Approve this refund?", ok: "Yes, refund"}

    @impl true
    def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &(&1.key == "condition"))
  end

  @path "/admin/dashboard/automation/decisions"

  setup :serve_localhost!

  setup :automation_site

  setup %{site: site, admin: admin} do
    %{opts: [actor: admin, tenant: site.id]}
  end

  defp run!(ctx, name, steps, pipes \\ []) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => pipes
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(ctx.opts)

    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()
    run
  end

  defp ask(id, name),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => name,
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  defp check(id),
    do: %{
      "id" => id,
      "type" => "condition",
      "name" => "Check " <> id,
      "settings" => %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
    }

  defp question(id) do
    form = %{
      "fields" => [
        %{
          "name" => "tag",
          "type" => "select",
          "label" => "Tag",
          "options" => [
            %{"value" => "guides", "label" => "Guides"},
            %{"value" => "reference", "label" => "Reference"}
          ]
        }
      ]
    }

    %{
      "id" => id,
      "type" => "question",
      "name" => "Which tag fits?",
      "settings" => %{
        "prompt" => "Which tag fits this post?",
        "answered_by" => ["role:publisher"],
        "form" => form,
        "on_timeout" => "reject"
      }
    }
  end

  defp brief(id) do
    form = %{
      "fields" => [
        %{"name" => "title", "type" => "string", "label" => "Title", "required" => true},
        %{"name" => "count", "type" => "integer", "label" => "How many", "min" => 1},
        %{"name" => "urgent", "type" => "boolean", "label" => "Urgent"}
      ]
    }

    %{
      "id" => id,
      "type" => "question",
      "name" => "Write the brief",
      "settings" => %{
        "prompt" => "What should the post say?",
        "answered_by" => ["role:publisher"],
        "form" => form,
        "on_timeout" => "reject"
      }
    }
  end

  defp reload_run(ctx, run), do: MishkaAutomation.get_run!(run.id, ctx.opts)

  test "a card's time left is amber under an hour and in the design's words", ctx do
    soon = run!(ctx, "Soon", [ask("ask", "Approve the soon post")])
    run!(ctx, "Later", [ask("ask", "Approve the later post")])

    MishkaAutomation.Wait
    |> Ash.Query.filter(run_id == ^soon.id)
    |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
    |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), 630)})

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    soon = element(view, "[data-testid=deck-card]", "soon post") |> render()
    later = element(view, "[data-testid=deck-card]", "later post") |> render()

    assert count(soon, "[data-testid=card-left][data-warning]") == 1
    assert unmarked(soon |> left() |> LazyHTML.text() |> String.trim()) == "10 min"
    assert count(later, "[data-testid=card-left][data-warning]") == 0
    assert later |> left() |> LazyHTML.text() |> unmarked() =~ ~r/\d+ h \d+ min/
  end

  test "a look's card names its Guard's look and says a refusal stops the run", ctx do
    looked = run!(ctx, "Looked", [Map.put(check("c"), "review", "before")])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=chosen-look]", "Its Guard: a look before it runs")

    view |> element("[data-testid=chosen-reject]") |> render_click()
    assert render(view) =~ "The run stops with your reason. The step never runs."

    reject(view, %{"note" => "Not this one.", "reason_kind" => "not_now"})
    drain()
    assert reload_run(ctx, looked).state == :cancelled
  end

  # A name of a tool has no space to break at, and JSON none either: a browser breaks them anywhere.
  test "a long name and the arguments under it break inside the card's own column", ctx do
    name = "extension:products_and_orders:synchronise_everything_with_the_warehouse"
    run!(ctx, "Long", [ask("ask", name)])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    wraps = &~s([data-testid=#{&1}][class~="[overflow-wrap:anywhere]"])
    assert has_element?(view, wraps.("chosen-head") <> " [data-testid=chosen-title]", name)
    assert has_element?(view, wraps.("chosen-wants") <> " [data-testid=chosen-subject]")
  end

  defp left(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=card-left]")

  defp count(html, selector),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> Enum.count()

  test "the first waiting card is chosen; a tab change clears it; each tab says when it is empty",
       ctx do
    run!(ctx, "First", [ask("ask", "Approve the first post")])
    run!(ctx, "Second", [ask("ask", "Approve the second post")])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    assert has_element?(view, "[data-testid=chosen-title]", "Approve the first post")
    assert has_element?(view, "[data-testid=deck-tabs-waiting]", "2")

    assert view |> element("[data-testid=deck-card]", "first post") |> render() =~ "Approval"

    refute view |> element("[data-testid=deck-card]", "first post") |> render() =~
             "Outside action"

    view |> element("[data-testid=deck-tabs-answered]") |> render_click()
    assert_patch(view, @path <> "?tab=answered")
    render_async(view)
    assert has_element?(view, "[data-testid=deck-empty]", "You answered nothing yet today")
    refute has_element?(view, "[data-testid=chosen-card]")

    view |> element("[data-testid=deck-tabs-expired]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=deck-empty]", "No card ended without an answer")

    {:ok, empty, _html} =
      live(narrow_conn(ctx.site, ["admin:dashboard:automation:decision"]), @path)

    render_async(empty)
    assert has_element?(empty, "[data-testid=deck-empty]", "Nothing waits for you")
    assert has_element?(empty, "[data-testid=card-none]", "The deck is empty")

    assert has_element?(
             empty,
             "[data-testid=card-none] [data-testid=card-none-icon][data-tone=mute]"
           )
  end

  test "every waiting card can be reached: Show more cards adds the next page", ctx do
    run!(ctx, "Many", [ask("ask", "Approve a post")])

    Ecto.Adapters.SQL.query!(
      Application.fetch_env!(:mishka_cms_core, :repo),
      """
      INSERT INTO mishka_automation_waits
      SELECT (jsonb_populate_record(NULL::mishka_automation_waits,
        to_jsonb(w) || jsonb_build_object('id', gen_random_uuid(), 'key', w.key || '-' || n))).*
      FROM mishka_automation_waits w, generate_series(1, 54) AS n
      WHERE w.kind = 'decision' AND w.state = 'open'
      """
    )

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    assert has_element?(view, "[data-testid=deck-tabs-waiting]", words("55"))
    assert length(deck_ids(view)) == 50
    assert has_element?(view, "[data-testid=deck-more-foot]", words("50 of 55 cards shown"))

    view |> element("[data-testid=deck-more]") |> render_click()
    render_async(view)

    assert length(deck_ids(view)) == 55
    refute has_element?(view, "[data-testid=deck-more]")
  end

  test "the second page of Expired holds each card once, in order, with one that ended meanwhile",
       ctx do
    now = DateTime.utc_now()
    card = many_cards!(ctx, 60, &%{state: :expired, until: DateTime.add(now, -&1, :minute)})
    {:ok, view, _html} = live(ctx.conn, @path <> "?tab=expired")
    render_async(view)

    first = deck_ids(view)
    assert length(first) == 50
    assert first == card |> ended_first() |> Enum.take(50)

    late = clone!(card, %{state: :expired, until: now})
    view |> element("[data-testid=deck-more]") |> render_click()

    assert [newest | rest] = deck_ids(view)
    assert newest == late.id
    assert Enum.take(rest, 50) == first
    assert [newest | rest] == ended_first(card)
    assert length(rest) == 60
    assert rest == Enum.uniq(rest)
    refute has_element?(view, "[data-testid=deck-more]")
  end

  test "the second page of Waiting holds each card once, in order, without those that left meanwhile",
       ctx do
    now = DateTime.utc_now()
    card = many_cards!(ctx, 60, &%{until: DateTime.add(now, 100 + &1, :minute)})
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    first = deck_ids(view)
    assert length(first) == 50
    assert first == card |> waiting_first() |> Enum.take(50)

    [answered, expired] = [Enum.at(first, 10), Enum.at(first, 20)]

    MishkaAutomation.Wait
    |> Ash.get!(answered, tenant: card.site_id, authorize?: false)
    |> Ash.Seed.update!(%{state: :answered, answer: %{"answer" => "approved"}, answered_at: now})

    MishkaAutomation.Wait
    |> Ash.get!(expired, tenant: card.site_id, authorize?: false)
    |> Ash.Seed.update!(%{state: :expired, until: now})

    view |> element("[data-testid=deck-more]") |> render_click()

    all = deck_ids(view)
    assert all == Enum.uniq(all)
    refute expired in all

    # The answered one may still show its answer in its place for a moment.
    waiting = List.delete(all, answered)
    assert waiting == waiting_first(card)
    assert length(waiting) == 58
    refute has_element?(view, "[data-testid=deck-more]")
  end

  # `count` cards of one site, the first asked by a real run and the others like it, each with what
  # `attrs` gives for its place.
  defp many_cards!(ctx, count, attrs) do
    run!(ctx, "Many", [ask("ask", "Approve a post")])

    card =
      MishkaAutomation.Wait
      |> Ash.Query.filter(kind == :decision)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Seed.update!(attrs.(1))

    Enum.each(2..count, &clone!(card, attrs.(&1)))
    card
  end

  defp clone!(card, attrs) do
    fields = Ash.Resource.Info.attribute_names(MishkaAutomation.Wait)

    card
    |> Map.take(MapSet.to_list(fields))
    |> Map.delete(:id)
    |> Map.reject(&match?({_field, %Ash.NotLoaded{}}, &1))
    |> Map.put(:key, "ask-" <> Ecto.UUID.generate())
    |> Map.merge(attrs)
    |> then(&Ash.Seed.seed!(MishkaAutomation.Wait, &1, tenant: card.site_id))
  end

  defp ended_first(card), do: ids_by_end(card, :expired, :desc)
  defp waiting_first(card), do: ids_by_end(card, :open, :asc)

  defp ids_by_end(card, state, order) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(kind == :decision and state == ^state)
    |> Ash.read!(tenant: card.site_id, authorize?: false)
    |> Enum.sort_by(& &1.until, {order, DateTime})
    |> Enum.map(& &1.id)
  end

  test "approving a card answers it, picks the next one and offers to follow the run", ctx do
    first = run!(ctx, "First", [ask("ask", "Approve the first post")])
    run!(ctx, "Second", [ask("ask", "Approve the second post")])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    approve(view)

    assert render(view) =~ "Approved. The run goes on."
    assert render(view) =~ "Follow the run"
    assert has_element?(view, "[data-testid=chosen-title]", "Approve the second post")
    drain()
    assert reload_run(ctx, first).state == :succeeded

    view |> element("[data-testid=deck-tabs-answered]") |> render_click()
    # The page keeps the Waiting tab's cards until the Answered tab's are read.
    render_async(view)
    assert has_element?(view, "[data-testid=lately-row]", "Approve the first post")
    view |> element("[data-testid=lately-row]") |> render_click()
    assert has_element?(view, "[data-testid=drawer-answer]", "The run went on")

    [answered_id] = deck_ids(view)
    render_patch(view, address("answered", answered_id))
    render_async(view)
    assert has_element?(view, "[data-testid=result-box]", "The run went on and finished.")
    refute has_element?(view, "[data-testid=result-box]", "is going on")
  end

  test "an answered card left open says how its run ended the moment it ends", ctx do
    run = run!(ctx, "First", [ask("ask", "Approve the first post")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    [card_id] = deck_ids(view)
    approve(view)

    render_patch(view, address("answered", card_id))
    render_async(view)
    assert has_element?(view, "[data-testid=result-box]", "The run is going on.")

    drain()
    assert reload_run(ctx, run).state == :succeeded
    # The run's news makes the page ask itself for one read, behind this call.
    render(view)
    assert has_element?(view, "[data-testid=result-box]", "The run went on and finished.")
  end

  test "a card that comes while the deck is being read stays on it", ctx do
    run!(ctx, "First", [ask("ask", "Approve the first post")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    [first] = deck_ids(view)

    reading = hold_next_deck_read(view)
    render_patch(view, address("waiting", first))
    assert_receive {:deck_read, ^reading, reader}

    run!(ctx, "Second", [ask("ask", "Approve the second post")])
    # The card's news makes the page ask itself for one read, behind this call.
    render(view)
    send(reader, :go_on)
    render_async(view)
    assert length(deck_ids(view)) == 2
  end

  # Stops the page's next read of its deck, once it has read its cards, until it is told `:go_on`.
  defp hold_next_deck_read(view) do
    ref = make_ref()
    prefix = Application.fetch_env!(:mishka_cms_core, :repo).config()[:telemetry_prefix]
    held = %{test: self(), page: view.pid, ref: ref}
    :ok = :telemetry.attach(ref, prefix ++ [:query], &__MODULE__.hold_deck_read/4, held)
    on_exit(fn -> :telemetry.detach(ref) end)
    ref
  end

  @doc false
  def hold_deck_read(_event, _took, %{source: "mishka_automation_workflows"}, held) do
    if self() not in [held.page, held.test] and held.page in Process.get(:"$ancestors", []) do
      :telemetry.detach(held.ref)
      send(held.test, {:deck_read, held.ref, self()})

      receive do
        :go_on -> :ok
      end
    end
  end

  def hold_deck_read(_event, _took, _query, _held), do: :ok

  describe "below 900px, as a mail app" do
    test "the list opens each card on its own view by its address, Back leads to the list",
         ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)

      assert phone_list?(view)
      [first_id, second_id] = deck_ids(view)

      assert has_element?(
               view,
               "#open-#{second_id}[data-testid=phone-open][href='#{address("waiting", second_id)}']"
             )

      assert has_element?(view, "#open-#{second_id}[data-phx-link-state=push]")
      view |> element("#open-#{second_id}") |> render_click()
      assert_patch(view, address("waiting", second_id))
      render_async(view)

      refute phone_list?(view)
      assert has_element?(view, "#phone-back-#{second_id}[href='#{@path}?tab=waiting']")
      assert has_element?(view, "[data-testid=phone-pos]", words("Card 2 of 2"))
      assert has_element?(view, "[data-testid=chosen-title]", words("Approve the second post"))

      for button <- ["phone-reject", "phone-approve", "phone-give"],
          do: assert(has_element?(view, "[data-testid=phone-bar] [data-testid=#{button}]"))

      view |> element("[data-testid=phone-back]") |> render_click()
      assert_patch(view, @path <> "?tab=waiting")
      render_async(view)

      assert phone_list?(view)
      assert has_element?(view, "#back-from-#{second_id}")

      {:ok, reloaded, _html} = live(ctx.conn, address("waiting", first_id))
      render_async(reloaded)
      refute phone_list?(reloaded)
      assert has_element?(reloaded, "[data-testid=phone-pos]", words("Card 1 of 2"))
    end

    test "a card beyond the ones the list shows says its place and what is next", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      [card] = MishkaAutomation.deck_waiting!(actor: ctx.admin, tenant: ctx.site.id)

      copies =
        for n <- 1..52 do
          Generator.past_card(card, %{
            id: Ash.UUIDv7.generate(),
            key: "copy-#{n}",
            title: "Copy #{n}",
            inserted_at: DateTime.add(card.inserted_at, n, :second)
          })
        end

      assert Generator.seed_all(copies) == 52
      all = MishkaAutomation.deck_waiting!(actor: ctx.admin, tenant: ctx.site.id)
      places!(ctx, all)

      # The newest card is given to the reader: it stands first, and every place moves with it.
      newest = List.last(all)
      Ash.Seed.update!(newest, %{given_to_id: ctx.admin.id, given_at: DateTime.utc_now()})
      given_first = MishkaAutomation.deck_waiting!(actor: ctx.admin, tenant: ctx.site.id)

      assert Enum.map(given_first, & &1.id) == [
               newest.id | all |> Enum.drop(-1) |> Enum.map(& &1.id)
             ]

      places!(ctx, given_first)

      # Nobody else's deck changes for it.
      other =
        create_admin("p#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
          "admin:dashboard:automation:*"
        ])

      theirs = MishkaAutomation.deck_waiting!(actor: other, tenant: ctx.site.id)
      assert Enum.map(theirs, & &1.id) == Enum.map(all, & &1.id)
    end

    defp places!(ctx, cards) do
      ids = Enum.map(cards, & &1.id)
      conn = log_in(build_conn_for_host(), ctx.admin)

      for {at, next} <- [{50, 51}, {52, 53}, {53, 1}] do
        {:ok, view, _html} = live(conn, address("waiting", Enum.at(ids, at - 1)))
        render_async(view)

        assert has_element?(view, "[data-testid=phone-pos]", words("Card #{at} of 53"))

        to = address("waiting", Enum.at(ids, next - 1))
        assert has_element?(view, "[data-testid=phone-next][href='#{to}']")
      end
    end

    test "Look at the next one first opens the next waiting card and leaves this one waiting",
         ctx do
      first = run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      {:ok, view, _html} = live(ctx.conn, address("waiting", second_id))
      render_async(view)
      assert has_element?(view, "[data-testid=phone-pos]", words("Card 2 of 2"))

      assert has_element?(
               view,
               "[data-testid=phone-bar] [data-testid=phone-next][href='#{address("waiting", first_id)}']",
               words("Look at the next one first")
             )

      view |> element("[data-testid=phone-next]") |> render_click()
      assert_patch(view, address("waiting", first_id))
      render_async(view)

      assert has_element?(view, "[data-testid=phone-pos]", words("Card 1 of 2"))
      assert has_element?(view, "[data-testid=chosen-title]", words("Approve the first post"))
      assert reload_run(ctx, first).state == :waiting

      view |> element("[data-testid=phone-approve]") |> render_click()
      settle(view)
      assert_patch_kind(view, address("waiting", second_id), :replace)
      render_async(view)
      assert has_element?(view, "[data-testid=phone-pos]", words("Card 1 of 1"))
      refute has_element?(view, "[data-testid=phone-next]")
    end

    test "an answer from the bar opens the next card, and the last one leads to the list", ctx do
      first = run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      {:ok, view, _html} = live(ctx.conn, address("waiting", first_id))
      render_async(view)
      view |> element("[data-testid=phone-approve]") |> render_click()
      assert unmarked(render(view)) =~ "Approved. The run goes on."
      settle(view)
      assert_patch_kind(view, address("waiting", second_id), :replace)
      render_async(view)
      assert has_element?(view, "[data-testid=phone-pos]", words("Card 1 of 1"))
      drain()
      assert reload_run(ctx, first).state == :succeeded

      view |> element("[data-testid=phone-reject]") |> render_click()

      reject(view, %{
        "reason_kind" => "not_now",
        "note" => "Not this week.",
        "keep_lesson" => "false"
      })

      assert_patch_kind(view, @path <> "?tab=waiting", :replace)
      render_async(view)

      assert phone_list?(view)
      assert has_element?(view, "[data-testid=deck-empty]", words("Nothing waits for you"))
    end

    test "an answered card and an ended one open on their own view, not in the drawer", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      ended = run!(ctx, "Second", [ask("ask", "Approve the second post")])

      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^ended.id)
      |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
      |> Ash.Seed.update!(%{state: :expired, until: DateTime.add(DateTime.utc_now(), -60)})

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      approve(view)
      render_async(view)

      view |> element("[data-testid=deck-tabs-answered]") |> render_click()
      render_async(view)
      [answered_id] = deck_ids(view)

      assert has_element?(
               view,
               "#lately-open-#{answered_id}[href='#{address("answered", answered_id)}']"
             )

      view |> element("#open-#{answered_id}") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=result-box]")
      refute has_element?(view, "[data-testid=phone-bar]")

      view |> element("[data-testid=phone-back]") |> render_click()
      view |> element("[data-testid=deck-tabs-expired]") |> render_click()
      render_async(view)
      [ended_id] = deck_ids(view)

      view |> element("#open-#{ended_id}") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=ended-card]", "Approve the second post")
      assert has_element?(view, "[data-testid=ended-card] [data-testid=drawer-expired]")
      assert count(render(view), "[data-testid=drawer-expired]") == 1
    end
  end

  # Below 900px the list shows and the card is hidden while no card is in the address.
  defp phone_list?(view) do
    deck = view |> element("[data-testid=decisions-deck]") |> render()
    card = view |> element("[data-testid=decisions-card]") |> render()

    hidden? = fn html ->
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("class")
      |> List.first("")
      |> Kernel.||("")
      |> String.contains?("max-[900px]:hidden")
    end

    not hidden?.(deck) and hidden?.(card)
  end

  # Waits for the patch the page made on its own to `to` and checks how the browser history takes
  # it: `:replace` swaps the current entry (the next card after an answer), `:push` adds one.
  defp assert_patch_kind(%{proxy: {ref, topic, _}}, to, kind),
    do: assert_receive({^ref, {:patch, ^topic, %{to: ^to, kind: ^kind}}})

  defp deck_ids(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=deck-card]")
    |> LazyHTML.attribute("data-card")
  end

  defp address(tab, card), do: @path <> "?" <> URI.encode_query(%{"card" => card, "tab" => tab})

  test "a risky card asks first; a refusal needs words; a question needs an option", ctx do
    plug_in(:card_classes, MishkaAutomation.Test.RiskyCards)

    risky =
      run!(ctx, "Refunds", [ask("ask", "Refund order 20418"), check("pay")], [
        %{"from" => "ask", "to" => "pay", "on" => "approved"}
      ])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=card-kind]", words("Refund"))
    approve(view)
    assert unmarked(render(view)) =~ "Approve this refund?"
    assert reload_run(ctx, risky).state == :waiting

    view |> element("[data-testid=chosen-reject]") |> render_click()
    refute has_element?(view, "[id^=reject-form] input[type=radio][checked]")
    reject(view, %{"note" => "It is wrong."})
    assert has_element?(view, "[id^=reject-form]", words("Pick why it is rejected."))
    reject(view, %{"note" => " ", "reason_kind" => "not_now"})
    assert has_element?(view, "[id^=reject-form]", words("A refusal needs a reason"))
    assert reload_run(ctx, risky).state == :waiting

    reject(view, %{"note" => "Too early.", "reason_kind" => "not_now", "keep_lesson" => "false"})

    assert unmarked(render(view)) =~ "Rejected. The run was stopped and the reason was kept."

    run!(ctx, "Tags", [question("pick")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=chosen-option]", words("Guides"))
    approve(view)
    assert unmarked(render(view)) =~ "Pick one of the three answers first."

    view |> element("[data-testid=chosen-option]", "Reference") |> render_click()
    approve(view)
    assert unmarked(render(view)) =~ "Answered: &quot;Reference&quot;. The run goes on."
  end

  test "a card in a group that counts approvals says the group decides, and rejecting it leaves the run waiting",
       ctx do
    draft = %{
      "meta" => %{"name" => "Three teams"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "teams",
          "name" => "Teams",
          "mode" => "together",
          "rules" => %{"join" => "approvals", "count" => 2}
        }
      ],
      "steps" => for(n <- 1..3, do: "team_#{n}" |> ask("Team #{n}") |> Map.put("group", "teams")),
      "pipes" => []
    }

    workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    drain()

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    refute has_element?(view, "[data-testid=card-kind]", "Outside action")

    view |> element("[data-testid=chosen-reject]") |> render_click()
    assert has_element?(view, "[data-testid=reject-submit]", "Reject")
    refute has_element?(view, "[data-testid=reject-submit]", "stop")
    assert render(view) =~ "Enough approvals"
    refute render(view) =~ "Nothing after this step happens"

    reject(view, %{"note" => "Not this team.", "reason_kind" => "not_now"})
    refute render(view) =~ "The run was stopped"
    drain()
    assert reload_run(ctx, run).state == :waiting

    view |> element("[data-testid=deck-tabs-answered]") |> render_click()
    view |> element("[data-testid=lately-row]") |> render_click()
    refute has_element?(view, "[data-testid=drawer-answer]", "Stopped")
    assert has_element?(view, "[data-testid=drawer-answer]", "Counted by the group")
  end

  test "a card that was answered in a chat says from which", ctx do
    run!(ctx, "Chatted", [ask("ask", "Approve the poster")], [])
    [card] = Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false, page: false)
    context = MishkaAutomation.Resources.Changes.KeepAnswer.in_chat("telegram")
    approved = %{answer: %{"answer" => "approved"}}

    {:ok, _done} =
      MishkaAutomation.Scope.update(card, :answer, approved, ctx.admin, context: context)

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    view |> element("[data-testid=deck-tabs-answered]") |> render_click()
    render_async(view)
    view |> element("[data-testid=lately-row]") |> render_click()
    render_async(view)
    drawer = view |> element("[data-testid=drawer-answer]") |> render()
    assert MishkaCmsCore.Localized.unmark(drawer) =~ "from Telegram"
  end

  test "an ended card of a step set to approve says the run went on, in its row and its drawer",
       ctx do
    step = put_in(ask("ask", "Approve the late post"), ["settings", "on_timeout"], "approve")

    run =
      run!(ctx, "Late", [step, check("then")], [
        %{"from" => "ask", "to" => "then", "on" => "approved"}
      ])

    MishkaAutomation.Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    drain()
    assert reload_run(ctx, run).state == :succeeded

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    view |> element("[data-testid=deck-tabs-answered]") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-testid=lately-row]", "The run went on")
    refute has_element?(view, "[data-testid=lately-row]", "Stopped")

    view |> element("[data-testid=lately-row]") |> render_click()
    assert has_element?(view, "[data-testid=drawer-expired-then]", "The run went on")
    refute has_element?(view, "[data-testid=drawer-expired]", "stopped")
  end

  test "a cap's card takes the new cap on it, and links the budget", ctx do
    budget = budget!(ctx.site, cap: 10, at_limit: :ask)
    named = Ash.load!(budget, [:name], authorize?: false, tenant: ctx.site.id)
    {:ok, card} = CapCard.open_budget(named, ["user:" <> ctx.admin.id])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=chosen-title]", "Raise the budget of")
    assert has_element?(view, "[data-testid=chosen-cap]", "Open its cap")
    form = "#question-#{card.id}-form"

    view |> form(form) |> render_submit(%{"form" => %{"answer" => %{"cap" => "10"}}})
    assert unmarked(render(view)) =~ "The new cap, in US dollars is at least 10.01."

    view |> form(form) |> render_submit(%{"form" => %{"answer" => %{"cap" => "25.50"}}})
    assert unmarked(render(view)) =~ "The cap is raised. Its model calls go on."

    raised =
      Ash.get!(MishkaAutomation.Budget, budget.id, tenant: ctx.site.id, authorize?: false)

    assert Decimal.equal?(raised.cap, "25.5")
  end

  test "rejecting a cap's card says the cap stays, and offers no lesson", ctx do
    budget = budget!(ctx.site, cap: 10, at_limit: :ask)
    named = Ash.load!(budget, [:name], authorize?: false, tenant: ctx.site.id)
    {:ok, card} = CapCard.open_budget(named, ["user:" <> ctx.admin.id])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    refute render(view) =~ "becomes a lesson to review"
    view |> element("[data-testid=chosen-reject]") |> render_click()
    assert has_element?(view, "[id^=reject-form]", "In your words")
    refute has_element?(view, "[id^=reject-form]", "Keep this as a lesson")

    reject(view, %{"note" => "Next month.", "reason_kind" => "not_now"})
    assert unmarked(render(view)) =~ "Rejected. The cap stays as it is."

    {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
    render_async(view)
    html = unmarked(render(view))
    assert html =~ "The cap stays as it is."
    refute html =~ "The run was stopped"

    sent = Ash.get!(MishkaAutomation.Wait, card.id, tenant: ctx.site.id, authorize?: false)
    assert {sent.answer_kind, sent.answer["lesson"]} == {:rejected, false}
  end

  test "a typed answer is not left without asking: another card, a tab, a link", ctx do
    for name <- ["Briefs", "More briefs"], do: run!(ctx, name, [brief("brief")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    id = card_id(view)
    typed = %{"form" => %{"answer" => %{"title" => "Spring", "count" => "3"}}}
    view |> form("#question-#{id}-form", typed) |> render_change()
    assert Leaving.armed?(view)

    # The card that is open already loses nothing.
    render_click(view, "pick", %{"id" => id})
    render_async(view)
    refute Leaving.asks?(view)
    assert has_element?(view, "#question-#{id}-form input[value=Spring]")
    assert Leaving.armed?(view)

    [other] =
      MishkaAutomation.Wait
      |> Ash.Query.filter(state == :open and id != ^id)
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)

    for leave <- [
          &render_click(&1, "pick", %{"id" => other.id}),
          &render_click(&1, "tab", %{"tab" => "answered"}),
          &Leaving.leave(&1, "/admin/dashboard/automation"),
          &Leaving.leave(&1, @path <> "?card=" <> other.id, step: true, patch: true)
        ] do
      leave.(view)
      assert Leaving.asks?(view)
      render_click(view, "question_cancel", %{})
      assert has_element?(view, "#question-#{id}-form input[value=Spring]")
    end

    render_click(view, "pick", %{"id" => other.id})
    render_submit(view, "question_confirm", %{})
    render_async(view)
    assert has_element?(view, "#question-#{other.id}-form")
    refute Leaving.armed?(view)
  end

  test "a question with its own fields is answered through its gervaz form", ctx do
    run = run!(ctx, "Briefs", [brief("brief")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    id = card_id(view)
    form = "#question-#{id}-form"
    assert has_element?(view, form <> " [name='form[answer][title]']")
    assert has_element?(view, form <> " [name='form[answer][count]']")
    assert has_element?(view, "[data-testid=chosen-approve][form='question-#{id}-form']")

    view
    |> form(form)
    |> render_submit(%{"form" => %{"answer" => %{"title" => " ", "count" => "0"}}})

    html = render(view)
    assert unmarked(html) =~ "Title is required."
    assert reload_run(ctx, run).state == :waiting

    view
    |> form(form, %{"form" => %{"answer" => %{"title" => "Spring", "count" => "3"}}})
    |> render_change()

    assert Leaving.armed?(view)

    view
    |> form(form)
    |> render_submit(%{
      "form" => %{"answer" => %{"title" => "Spring sale", "count" => "3", "urgent" => "true"}}
    })

    assert unmarked(render(view)) =~ "The run goes on."
    refute Leaving.armed?(view)

    answered =
      MishkaAutomation.Wait
      |> Ash.get!(id, tenant: ctx.site.id, authorize?: false)

    assert answered.state != :open

    assert answered.answer["answer"] == %{
             "title" => "Spring sale",
             "count" => 3,
             "urgent" => true
           }
  end

  test "a date long past is asked about before the answer goes", ctx do
    fields = [
      %{"name" => "day", "type" => "date", "label" => "Day"},
      %{"name" => "title", "type" => "string", "label" => "Title"}
    ]

    step = put_in(brief("brief"), ["settings", "form"], %{"fields" => fields})
    run!(ctx, "Briefs", [step])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    id = card_id(view)

    send_day = fn day ->
      answer = %{"day" => day, "title" => "Spring"}

      view
      |> form("#question-#{id}-form", %{"form" => %{"answer" => answer}})
      |> render_submit()

      render(view)
    end

    send_day.("2016-05-01")
    assert has_element?(view, "#admin-question", words("Day: 2016-05-01"))
    assert card!(ctx, id).state == :open

    view |> form("#admin-question-dialog", %{}) |> render_submit()
    assert card!(ctx, id).answer["answer"] == %{"day" => "2016-05-01", "title" => "Spring"}
  end

  test "a card made elsewhere slides in with a toast, and one answered elsewhere leaves", ctx do
    run!(ctx, "First", [ask("ask", "Approve the first post")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    run!(ctx, "Second", [ask("ask", "Approve the second post")])
    html = view |> settled() |> render()

    assert unmarked(html) =~ "A new decision waits: Approve the second post"
    assert has_element?(view, "[data-testid=deck-card].mk-new", words("Approve the second post"))

    {:ok, [first | _]} = MishkaAutomation.deck_waiting(ctx.opts)
    {:ok, _} = MishkaAutomation.answer_wait(first, %{"answer" => "approved"}, ctx.opts)
    settled(view)

    assert has_element?(view, "[data-settled=approved]", words("Approve the first post"))
    send(view.pid, {:settle, first.id})
    send(view.pid, {:folded, first.id})
    _ = render(view)

    refute has_element?(view, "[data-testid=deck-card]", words("Approve the first post"))
  end

  describe "the time left counts down in the browser (#76)" do
    test "the page sets no timer but the admin sidebar's: the time left is the hook's, from its end",
         ctx do
      run!(ctx, "Soon", [ask("ask", "Approve the soon post")])
      session = :trace.session_create(:decisions_timers, self(), [])
      on_exit(fn -> :trace.session_destroy(session) end)
      _ = :trace.function(session, {:erlang, :send_after, :_}, true, [])
      _ = :trace.function(session, {:erlang, :start_timer, :_}, true, [])
      _ = :trace.process(session, :new_processes, true, [:call])

      {:ok, view, _html} = live(ctx.conn, @path)
      settled(view)

      ref = :trace.delivered(session, view.pid)
      assert_receive {:trace_delivered, _pid, ^ref}
      assert timers_of(view.pid) -- [:sidebar_status_tick] == []

      [left] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=card-left]")
        |> Enum.to_list()

      assert LazyHTML.attribute(left, "phx-hook") == ["Countdown"]
      assert [_iso] = LazyHTML.attribute(left, "datetime")

      assert view
             |> element("[data-testid=chosen-status]")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.text()
             |> unmarked() =~
               ~r/Waiting · \d+ h \d+ min left/

      assert has_element?(view, "[data-testid=chosen-status] [phx-hook=Countdown][datetime]")
    end

    for role <- [:site_admin, :master] do
      test "a card that ends through its job leaves an open page (#{role})", ctx do
        run = run!(ctx, "Late", [ask("ask", "Approve the late post")])
        run!(ctx, "Kept", [ask("ask", "Approve the kept post")])

        MishkaAutomation.Wait
        |> Ash.Query.filter(run_id == ^run.id and state == :open)
        |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
        |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), -60)})

        {:ok, view, _html} = live(conn_of(ctx, unquote(role)), @path)
        render_async(view)
        assert has_element?(view, "[data-testid=deck-card]", "Approve the late post")
        ref = watch_telemetry([LivePage.settled_event()])

        AshOban.Test.schedule_and_run_triggers({MishkaAutomation.Wait, :expire})

        assert_receive {_event, ^ref, _measurements, %{page: Index}}
        render_async(view)
        refute has_element?(view, "[data-testid=deck-card]", "Approve the late post")
        assert has_element?(view, "[data-testid=deck-card]", "Approve the kept post")
        assert has_element?(view, "[data-testid=deck-tabs-expired]", "1")
      end
    end

    defp conn_of(ctx, :site_admin), do: ctx.conn

    defp conn_of(_ctx, :master) do
      master =
        create_admin("m#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      log_in(build_conn_for_host(), master)
    end

    # The messages the page's process set a timer to send itself, from the trace in the mailbox.
    defp timers_of(pid) do
      receive do
        {:trace, ^pid, :call, {:erlang, _timer, [_time, ^pid, message | _]}} ->
          [message | timers_of(pid)]

        {:trace, _other, :call, _call} ->
          timers_of(pid)
      after
        0 -> []
      end
    end
  end

  test "another extension's panel is drawn on the chosen card", ctx do
    Installer.register!(MishkaAutomation.Test.DecisionPanels, PageParts.event())
    run!(ctx, "First", [ask("ask", "Approve the first post")])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=card-notes]", "Approve the first post")
  end

  test "the reminders and end times need a place to send cards to", ctx do
    # A site's admin saves the site's own values: the settings cache is the node's, so a global
    # value would reach every other test.
    conn = narrow_conn(ctx.site, ["admin:dashboard:automation:*"])
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    view |> element("[data-testid=decisions-rules]") |> render_click()
    rules = "[id^=rules-form] form"
    assert has_element?(view, rules, "Built in, nobody changed it.")
    refute has_element?(view, rules, "Set for this site.")

    view
    |> form(rules, %{"form" => %{"remind_after" => "15", "ends_after" => "4", "channels" => [""]}})
    |> render_submit()

    assert has_element?(view, "[id^=rules-form]", "Choose at least one place to send cards to.")
    assert MishkaAutomation.Decisions.Settings.get(ctx.site.id).ends_after == 24

    view
    |> form(rules)
    |> render_submit(%{
      "form" => %{
        "remind_after" => "15",
        "ends_after" => "4",
        "on_end" => "stop",
        "channels" => ["admin", "chat"]
      }
    })

    assert render(view) =~ "The reminders and end times are saved."

    assert %{ends_after: 4, channels: ["admin", "chat"]} =
             MishkaAutomation.Decisions.Settings.get(ctx.site.id)

    view |> element("[data-testid=decisions-rules]") |> render_click()
    assert has_element?(view, rules, "Set for this site.")
  end

  test "a site admin and a master with the site picked set how often a card reminds", ctx do
    master = create_user_with_permissions!(["*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    other = MishkaAutomation.Decisions.Settings.get(create_site!().id)
    rules = "[id^=rules-form] form"

    for {conn, was, most} <- [
          {narrow_conn(ctx.site, ["admin:dashboard:automation:*"]), "3", 5},
          {log_in(build_conn_for_host(), master), "5", 1}
        ] do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)
      view |> element("[data-testid=decisions-rules]") |> render_click()

      assert has_element?(
               view,
               rules <> " [name='form[remind_most]'] option[selected][value='#{was}']"
             )

      assert has_element?(view, rules, "Remind at most")
      assert has_element?(view, rules, "One person gets one reminder in this time")

      view |> form(rules, %{"form" => %{"remind_most" => to_string(most)}}) |> render_submit()

      assert render(view) =~ "The reminders and end times are saved."
      assert MishkaAutomation.Decisions.Settings.get(ctx.site.id).remind_most == most
    end

    assert MishkaAutomation.Decisions.Settings.get(create_site!().id) == other
  end

  test "the Reject window draws in a rejection's rose and Ask for changes keeps the indigo",
       ctx do
    run!(ctx, "Toned", [check("first"), ask("ask", "Approve the draft")], [
      %{"from" => "first", "to" => "ask", "on" => "false"}
    ])

    %{reject: reject, changes: changes} = Index.window_ids()

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    view |> element("[data-testid=chosen-reject]") |> render_click()
    assert has_element?(view, "##{reject}-panel [data-tone=danger]")
    refute has_element?(view, "##{reject}-panel [data-tone=info]")

    view |> element("[data-testid=chosen-changes]") |> render_click()
    assert has_element?(view, "##{changes}-panel [data-tone=info]")
  end

  test "a card whose rounds of changes are used says so where the button was", ctx do
    run!(ctx, "Rounds", [check("first"), ask("ask", "Approve the draft")], [
      %{"from" => "first", "to" => "ask", "on" => "false"}
    ])

    for _round <- 1..2 do
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      assert has_element?(view, "[data-testid=chosen-changes]")
      refute has_element?(view, "[data-testid=chosen-rounds]")

      [open] = MishkaAutomation.list_waits!(ctx.opts) |> Enum.filter(&(&1.state == :open))
      words = %{"answer" => "changes", "back_to" => "first", "note" => "Plainer."}
      MishkaAutomation.answer_wait!(open, words, ctx.opts)
      drain()
    end

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    asked = "[data-testid=chosen-wants] [data-testid=card-changes]"
    assert has_element?(view, asked, "Plainer.")
    name = MishkaAutomation.People.display(ctx.admin)
    assert has_element?(view, asked, words("#{name} asked for changes"))

    for {rounds, button} <- [
          {"chosen-rounds", "chosen-changes"},
          {"phone-rounds", "phone-changes"}
        ] do
      assert has_element?(view, "[data-testid=#{rounds}]", words("All 2 rounds of changes"))
      refute has_element?(view, "[data-testid=#{button}]")
    end

    assert has_element?(view, "[data-testid=chosen-approve]")
  end

  test "what the yes runs itself stands apart from what follows only if the agent finishes",
       ctx do
    run = run!(ctx, "Agent", [ask("ask", "Let the agent use it?")])
    words = "Then, if the agent finishes"

    next = [
      %{"text" => "Create a project", "effect" => "change"},
      %{"text" => "Publish it", "effect" => "public", "later" => true}
    ]

    for {later, then_rows} <- [{next, [words]}, {Enum.take(next, 1), []}] do
      wait =
        MishkaAutomation.Wait
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)

      decision =
        Map.merge(wait.decision, %{"next" => later, "then" => List.first(then_rows)})

      Ash.Seed.update!(wait, %{decision: decision})
      {:ok, view, _html} = live(ctx.conn, @path)

      rows =
        view
        |> settled()
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=chosen-next] > li")
        |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))

      assert [first | rest] = rows
      assert first =~ "1 Create a project"
      assert Enum.take(rest, 1) == then_rows
      assert has_element?(view, "[data-testid=chosen-then]") == (then_rows != [])
      refute render(view) =~ "makes it public"
    end
  end

  test "the lesson switch of Reject saves what it shows, after the other inputs changed", ctx do
    run = run!(ctx, "Lesson", [ask("ask", "Approve the post")])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    view |> element("[data-testid=chosen-reject]") |> render_click()

    reject = "[id^=reject-form] form"
    switch = "[id^=reject-form] input[role=switch]"
    assert has_element?(view, switch <> "[checked]")

    for {target, values} <- [
          {"note", %{"note" => "Not this one.", "keep_lesson" => "true"}},
          {"reason_kind", %{"note" => "Not this one.", "reason_kind" => "not_now"}},
          {"keep_lesson", %{"note" => "Not this one.", "keep_lesson" => "false"}}
        ],
        do:
          view
          |> form(reject)
          |> render_change(%{"_target" => ["form", target], "form" => values})

    refute has_element?(view, switch <> "[checked]")
    assert has_element?(view, switch <> "[aria-checked=false]")

    reject(view, %{
      "note" => "Not this one.",
      "reason_kind" => "not_now",
      "keep_lesson" => "false"
    })

    [sent] =
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :answered)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert {sent.answer_kind, sent.answer["lesson"]} == {:rejected, false}
  end

  test "Ask for changes sends the run back to the step picked, with the words", ctx do
    run =
      run!(ctx, "Rounds", [check("first"), ask("ask", "Approve the draft")], [
        %{"from" => "first", "to" => "ask", "on" => "false"}
      ])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    view |> element("[data-testid=chosen-changes]") |> render_click()
    refute has_element?(view, "select[name=back_to]")
    assert has_element?(view, "[id^=changes-form] select[name='form[back_to]'] option", "first")

    changes = "[id^=changes-form] form"
    view |> form(changes) |> render_submit(%{"form" => %{"note" => " "}})
    assert has_element?(view, "[id^=changes-form]", "Say what should change")
    assert reload_run(ctx, run).state == :waiting

    view |> form(changes) |> render_submit(%{"form" => %{"note" => "Plainer."}})
    assert render(view) =~ "Sent back for changes."

    [sent] =
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :answered)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert {sent.answer_kind, sent.answer["back_to"], sent.answer["note"]} ==
             {:changes, "first", "Plainer."}
  end

  test "the card of a step's checks offers Try again, with words the step reads", ctx do
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["stand-in-small"],
      fallback: false
    )

    for text <- ["A long text about tea", "Tea"], do: AI.expect_call(stand_in, {:text, text})

    # The check asks at once, so its first round is the person's.
    short = %{
      "check" => "rule.length",
      "options" => %{"path" => "output.text", "most" => 10},
      "when_fails" => "ask"
    }

    write = %{
      "id" => "write",
      "type" => "ai.generate",
      "name" => "Write it",
      "settings" => %{"prompt" => "Write about tea."},
      "checks" => [short]
    }

    run = run!(ctx, "Checked", [write])
    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    assert has_element?(view, "[data-testid=chosen-changes]", "Try again")
    assert has_element?(view, "[data-testid=phone-changes]", "Try again")

    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    {:ok, theirs, _html} = live(log_in(build_conn_for_host(), master), @path)
    render_async(theirs)
    assert has_element?(theirs, "[data-testid=chosen-changes]", "Try again")

    view |> element("[data-testid=chosen-changes]") |> render_click()
    assert has_element?(view, "##{Index.window_ids().changes}-panel", "Try again")
    changes = "[id^=changes-form] form"
    view |> form(changes) |> render_submit(%{"form" => %{"note" => "One word."}})
    assert render(view) =~ "It is tried again with your words."

    drain()
    assert reload_run(ctx, run).state == :succeeded
    AI.assert_asked(stand_in)
    assert JSON.encode!(AI.assert_asked(stand_in).body["messages"]) =~ "One word."
  end

  test "the deck costs the same queries for many people and cards as for few", ctx do
    deck = fn tab ->
      MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index.deck(
        ctx.admin,
        ctx.site.id,
        tab,
        nil,
        0
      )
    end

    publisher! = fn ->
      person =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: person.id,
        role: :publisher,
        may_answer: true
      })
    end

    publisher!.()
    for name <- ["One", "Two"], do: run!(ctx, name, [ask("ask", "Approve #{name}")])
    {%{cards: [_, _], people: people}, few} = queries(fn -> deck.("waiting") end)

    for _ <- 1..6, do: publisher!.()
    for name <- ["Three", "Four"], do: run!(ctx, name, [ask("ask", "Approve #{name}")])
    {%{cards: [_, _, _, _], people: more}, many} = queries(fn -> deck.("waiting") end)

    assert length(more) == length(people) + 6
    assert length(many) == length(few)
    assert length(many) <= 10
    assert {_answered, answered} = queries(fn -> deck.("answered") end)
    assert length(answered) <= 8
  end

  test "Give it searches the people who may answer the card and hands it to the one picked",
       ctx do
    mate = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    outsider = create_user_with_permissions!([], site_id: ctx.site.id)
    run!(ctx, "First", [ask("ask", "Approve the first post")])

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)
    id = card_id(view)
    view |> element("[data-testid=chosen-give]") |> render_click()

    combobox = "[id^=search-select-give-form][id$=-to_id]"
    assert has_element?(view, "[id^=give-form] [role=combobox][phx-value-filter=to_id]")
    refute has_element?(view, "select[name=to_id]")

    view
    |> element(combobox)
    |> render_hook("relation_search", %{"filter" => "to_id", "value" => "@"})

    assert has_element?(
             view,
             "[id^=give-form][id$=-field-to_id]",
             MishkaAutomation.People.display(mate.email)
           )

    refute has_element?(
             view,
             "[id^=give-form][id$=-field-to_id]",
             MishkaAutomation.People.display(outsider.email)
           )

    view
    |> element(combobox)
    |> render_hook("relation_select", %{
      "filter" => "to_id",
      "id" => mate.id,
      "label" => to_string(mate.email)
    })

    view |> form("[id^=give-form] form") |> render_submit(%{"form" => %{"note" => "Yours."}})
    assert render(view) =~ "Given to"

    given = Ash.get!(MishkaAutomation.Wait, id, tenant: ctx.site.id, authorize?: false)
    assert given.given_to_id == mate.id
  end

  test "the give window and the given card say where the person gets it, by email too when it is on",
       ctx do
    mate = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    run!(ctx, "First", [ask("ask", "Approve the first post")])
    giver = log_in(build_conn_for_host(), ctx.admin)

    for {channels, where} <- [
          {["admin"], "in the admin."},
          {["admin", "email"], "in the admin and by email."}
        ] do
      {:ok, _} =
        MishkaCmsCore.Settings.put_as(
          ctx.admin,
          MishkaAutomation.Decisions.Settings.keys().channels,
          channels,
          site_id: ctx.site.id
        )

      {:ok, view, _html} = live(giver, @path)
      render_async(view)
      view |> element("[data-testid=chosen-give]") |> render_click()
      assert has_element?(view, "#give-window-sub", "They get it " <> where)

      card =
        Ash.get!(MishkaAutomation.Wait, card_id(view), authorize?: false, tenant: ctx.site.id)

      {:ok, _given} = MishkaAutomation.Scope.update(card, :give, %{to_id: mate.id}, ctx.admin)
      render_async(view)
      assert has_element?(view, "[data-testid=chosen-given]", "They were told " <> where)
    end
  end

  test "a given card tells its giver, its receiver and everybody else their own side of it",
       ctx do
    holder = fn email ->
      person = create_admin(email, ctx.site.id, ["admin:dashboard:automation:decision"])

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: person.id,
        role: :publisher,
        may_answer: true
      })

      person
    end

    [giver, receiver, other] =
      Enum.map(~w(gwen@example.com ruth@example.com otto@example.com), holder)

    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    run!(ctx, "First", [ask("ask", "Approve the first post")])

    views =
      Map.new(
        [giver: giver, receiver: receiver, other: other, master: master],
        fn {who, person} ->
          {:ok, view, _html} = live(log_in(build_conn_for_host(), person), @path)
          render_async(view)
          {who, view}
        end
      )

    id = card_id(views.giver)
    card = Ash.get!(MishkaAutomation.Wait, id, tenant: ctx.site.id, authorize?: false)
    refute has_element?(views.receiver, "[data-testid=chosen-given]")

    {:ok, _given} =
      MishkaAutomation.Scope.update(
        card,
        :give,
        %{to_id: receiver.id, note: "You know this post."},
        giver
      )

    said = &MishkaAutomation.People.display(&1)
    given = "[data-testid=chosen-given]"

    # Every open page hears of it, with no reload.
    for {who, said_to} <- [
          giver: "You gave this card to #{said.(receiver)}",
          receiver: "#{said.(giver)} gave you this card",
          other: "#{said.(giver)} gave this card to #{said.(receiver)}",
          master: "#{said.(giver)} gave this card to #{said.(receiver)}"
        ] do
      render_async(views[who])
      assert has_element?(views[who], given, words(said_to)), "#{who} reads: #{said_to}"
      face = if who == :giver, do: receiver, else: giver
      assert has_element?(views[who], ~s(#{given} [title="#{said.(face)}"]))
      assert has_element?(views[who], "[data-testid=chosen-given-note]", "You know this post.")
    end

    assert has_element?(views.receiver, "[data-testid=deck-card]", words("Given to you"))

    assert has_element?(
             views.other,
             "[data-testid=deck-card]",
             words("Given to #{said.(receiver)}")
           )

    # Who gave it, and who manages every card, takes it back; no button and no press for the rest.
    for who <- [:giver, :master],
        do: assert(has_element?(views[who], "[data-testid=chosen-take-back]"))

    for who <- [:receiver, :other] do
      refute has_element?(views[who], "[data-testid=chosen-take-back]")

      assert unmarked(render_hook(views[who], "take_back", %{"id" => id})) =~
               "Only the person who gave this card can take it back."
    end

    views.giver |> element("[data-testid=chosen-take-back]") |> render_click()
    assert unmarked(render(views.giver)) =~ "The card is only yours again."

    for {_who, view} <- views do
      render_async(view)
      refute has_element?(view, given)
    end
  end

  describe "who sees which card (#124)" do
    defp asked(id, name, by),
      do: put_in(ask(id, name), ["settings", "answered_by"], by)

    defp person!(site_id, permissions) do
      create_admin("p#{System.unique_integer([:positive])}@example.com", site_id, permissions)
    end

    defp titles(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=deck-card] .mt-\\[7px\\]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
      |> Enum.sort()
    end

    defp open(conn, path \\ @path) do
      {:ok, view, _html} = live(conn, path)
      render_async(view)
      view
    end

    defp other_site!(ctx) do
      other = automation_site(%{})
      cache_site(other.site)
      Map.merge(ctx, Map.put(other, :opts, actor: other.admin, tenant: other.site.id))
    end

    test "Look at it draws a draft as it will look, cleaned, and its HTML as written under it",
         ctx do
      draft =
        ~s|<h2>Teapot</h2><p onclick="x()">Holds <strong>one</strong> litre</p><script>1</script>|

      look = put_in(ask("a", "Look"), ["settings", "look_text"], draft)
      run!(ctx, "Drafts", [look])

      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
        view = open(conn)
        opening = element(view, "[data-testid=chosen-look-opening]")

        assert opening |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() =~
                 "Teapot Holds one litre"

        view |> element("button[phx-click=look]") |> render_click()
        seen = "[data-testid=drawer-look-html]"

        assert has_element?(view, "#{seen} h2", "Teapot")
        assert has_element?(view, "#{seen} p strong", "one")
        refute has_element?(view, "#{seen} script")
        refute has_element?(view, "#{seen} [onclick]")
        assert has_element?(view, "[data-testid=drawer-look-source] pre", draft)

        # The drawer is named after the card, so its line says whose card it is.
        drawer = view |> element("[role=dialog]:has([data-testid=drawer-look])") |> render()
        assert drawer |> String.split("Look") |> length() == 2
        assert drawer =~ "Drafts"
      end
    end

    test "what a yes leads to, as its step says it, stands on the card before it is answered",
         ctx do
      says = %{
        ask("one", "Pay it")
        | "settings" => %{
            "prompt" => "Pay it?",
            "answered_by" => ["role:publisher"],
            "risk" => "{{input.amount}} <b>leaves</b> the account."
          }
      }

      run!(ctx, "Pays", [says])

      for who <- [:site_admin, :master] do
        view = ctx |> conn_of(who) |> open()
        assert has_element?(view, "[data-testid=chosen-risk]", "What a yes leads to")
        assert has_element?(view, "[data-testid=chosen-risk]", "<b>leaves</b> the account.")
        refute has_element?(view, "[data-testid=chosen-risk] b")
      end
    end

    test "a card whose step says nothing of it leaves it to the steps after it", ctx do
      run!(ctx, "Plain", [ask("one", "Go on")])
      view = open(ctx.conn)
      assert has_element?(view, "[data-testid=chosen-title]")
      refute has_element?(view, "[data-testid=chosen-risk]")
    end

    test "a tool step's card says what the tool is handed, and its button opens the whole as text",
         ctx do
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      save = Tools.of("knowledge.save", ctx.site.id)
      {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, save, :ask)

      post =
        "# Teapots\n<script>alert(1)</script><b>One</b>\n" <> String.duplicate("A litre. ", 200)

      args = %{"title" => "Teapots", "text" => post}

      run!(ctx, "Notes", [
        %{
          "id" => "save",
          "type" => "cms.tool_call",
          "name" => "Save",
          "settings" => %{"tool" => "knowledge.save", "args" => args}
        }
      ])

      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
        view = open(conn)
        body = "[data-testid=chosen-body]"

        assert has_element?(view, "[data-testid=chosen-title]", "Knowledge: save")
        assert has_element?(view, body, "Title: Teapots")
        assert has_element?(view, body, "<script>alert(1)</script><b>One</b> A litre.")
        assert has_element?(view, body, ~s|more letters in "What it hands the tool"|)
        refute has_element?(view, "#{body} b")
        refute has_element?(view, "#{body} script")

        button = element(view, "[data-testid=chosen-look]", "What it hands the tool")
        render_click(button)
        whole = "[data-testid=drawer-look]"

        assert has_element?(view, whole, "<script>alert(1)</script><b>One</b>")

        assert view |> element(whole) |> render() =~
                 String.trim(String.duplicate("A litre. ", 200))

        refute has_element?(view, "#{whole} b")
        refute has_element?(view, "#{whole} script")
      end
    end

    test "an approval's card says what its yes also lets through, on its page and on the run's, and one press does both",
         ctx do
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      save = Tools.of("knowledge.save", ctx.site.id)
      {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, save, :ask)
      post = "<script>alert(1)</script> " <> String.duplicate("A litre. ", 200)

      run =
        run!(
          ctx,
          "One yes",
          [
            ask("ok", "Approve it"),
            %{
              "id" => "save",
              "type" => "cms.tool_call",
              "name" => "Save",
              "settings" => %{
                "tool" => "knowledge.save",
                "args" => %{"title" => "Teapots", "text" => post}
              }
            }
          ],
          [%{"from" => "ok", "to" => "save"}]
        )

      view = open(ctx.conn)
      {:ok, run_page, _html} = live(ctx.conn, "/admin/dashboard/automation/runs/" <> run.id)

      for page <- [view, run_page] do
        assert has_element?(page, "[data-testid=card-lets]", "This yes also lets through")
        assert has_element?(page, "[data-testid=card-let]", "Knowledge: save")
        assert has_element?(page, "[data-testid=card-let-lines]", "Title: Teapots")

        assert has_element?(
                 page,
                 "[data-testid=card-let-whole] summary",
                 "What it hands the tool"
               )

        assert has_element?(
                 page,
                 "[data-testid=card-let-whole]",
                 String.trim(String.duplicate("A litre. ", 200))
               )

        refute has_element?(page, "[data-testid=card-lets] script")
      end

      # A publisher answers the approval, and never the card of the tool, which asks the run's person.
      publisher =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: publisher.id, role: :publisher},
        ctx.opts
      )

      theirs = open(log_in(build_conn_for_host(), publisher))
      assert has_element?(theirs, "[data-testid=card-let]", "Knowledge: save")
      assert has_element?(theirs, "[data-testid=card-let-own]", "It asks on a card of its own.")
      refute has_element?(theirs, "[data-testid=card-let-lines]")
      refute render(theirs) =~ "Teapots"

      view |> element("[data-testid=chosen-approve]") |> render_click()
      render_submit(view, "question_confirm", %{})
      drain()

      assert MishkaAutomation.get_run!(run.id, ctx.opts).state == :succeeded
    end

    test "a card kept with its tool's key in the title says the tool's name, wherever the page draws it",
         ctx do
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      save = Tools.of("knowledge.save", ctx.site.id)
      {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, save, :ask)

      run!(ctx, "Notes", [
        %{
          "id" => "save",
          "type" => "cms.tool_call",
          "name" => "Save",
          "settings" => %{
            "tool" => "knowledge.save",
            "args" => %{"title" => "Teapots", "text" => "Hot."}
          }
        }
      ])

      [card] = Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false)
      Ash.Seed.update!(card, %{title: ~s(Let this workflow use "knowledge.save"?)})
      said = ~s(Let this workflow use "Knowledge: save"?)

      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
        view = open(conn)
        assert has_element?(view, "[data-testid=chosen-title]", said)
        refute unmarked(render(view)) =~ "use &quot;knowledge.save"
        assert has_element?(view, "[data-testid=card-tool-key]", "knowledge.save")
      end
    end

    test "the person a card names comes first under Who may answer, a master too, then the others",
         ctx do
      master = create_user_with_permissions!(["*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      by = ["user:" <> master.id]
      run!(ctx, "Named", [asked("one", "For the master", by)])

      named = MishkaAutomation.People.display(master)

      for {user, name} <- [{ctx.admin, "A master"}, {master, named}] do
        view = build_conn_for_host() |> log_in(user) |> open()

        [first | others] =
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-testid=chosen-people] > *")
          |> Enum.flat_map(&LazyHTML.attribute(&1, "title"))

        assert first == name
        assert MishkaAutomation.People.display(ctx.admin) in others
        assert has_element?(view, "[data-testid=chosen-who]", name)
        refute has_element?(view, "[data-testid=chosen-who]", "One named person")

        assert has_element?(
                 view,
                 "[data-testid=chosen-others]",
                 "People with full Automation may answer too."
               )
      end
    end

    test "an ended card says by name who was asked, with one read of the names", ctx do
      person = person!(ctx.site.id, ["admin:dashboard:automation:decision"])
      run!(ctx, "Named", [asked("one", "For one", ["user:" <> person.id])])
      [card] = MishkaAutomation.list_waits!(ctx.opts)
      ended = %{state: :expired, until: DateTime.add(DateTime.utc_now(), -60)}
      Ash.Seed.update!(card, ended)

      view = open(ctx.conn, @path <> "?tab=expired&card=" <> card.id)
      name = MishkaAutomation.People.display(person)
      assert has_element?(view, "[data-testid=drawer-expired]", name)
      refute has_element?(view, "[data-testid=drawer-expired]", "One named person")
    end

    test "a long permission name wraps under Who may answer", ctx do
      name = "admin:dashboard:my_shop:refunds:approve_without_a_second_look"
      run!(ctx, "Shared", [asked("one", "For the shop", ["permission:" <> name])])
      wrapped = "[data-testid=chosen-who].\\[overflow-wrap\\:anywhere\\]"

      assert ctx.conn
             |> open()
             |> has_element?(wrapped, MishkaAutomation.PlainWords.permission(name))
    end

    test "a permission of Automation is said in words", ctx do
      name = "admin:dashboard:automation:agents:write"
      run!(ctx, "Coding", [asked("one", "For the coders", ["permission:" <> name])])
      view = open(ctx.conn)
      assert has_element?(view, "[data-testid=chosen-who]", "who may change the coding agents")
      refute has_element?(view, "[data-testid=chosen-who]", name)
    end

    test "a person named by user:, role: or permission: sees and answers only their own card",
         ctx do
      by_user = person!(ctx.site.id, ["admin:dashboard:automation:decision"])

      by_role = person!(ctx.site.id, ["admin:dashboard:automation:decision"])

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: by_role.id,
        role: :publisher,
        may_answer: true
      })

      by_permission =
        person!(ctx.site.id, ["admin:dashboard:automation:decision", "admin:dashboard:blog:*"])

      run!(ctx, "User", [asked("ask", "For the user", ["user:" <> by_user.id])])
      run!(ctx, "Role", [ask("ask", "For the publishers")])

      run!(ctx, "Permission", [
        asked("ask", "For the blog", ["permission:admin:dashboard:blog:post"])
      ])

      other = other_site!(ctx)
      run!(other, "Elsewhere", [asked("ask", "Another site's", ["user:" <> by_user.id])])

      for {person, title} <- [
            {by_user, "For the user"},
            {by_role, "For the publishers"},
            {by_permission, "For the blog"}
          ] do
        conn = log_in(build_conn_for_host(), person)

        view =
          open(conn, @path <> "?site=#{other.site.id}&mine=1&workflow=#{Ash.UUID.generate()}")

        assert titles(view) == [title]
        assert has_element?(view, "[data-testid=deck-tabs-waiting]", "1")
        refute has_element?(view, "[data-testid=deck-picks]")
        refute has_element?(view, "[data-testid=deck-mine]")
        refute has_element?(view, "[data-testid=card-site]")

        approve(view)
        assert render(view) =~ "Approved. The run goes on."
      end
    end

    test "a role given elsewhere brings the cards it may answer without a reload", ctx do
      person = person!(ctx.site.id, ["admin:dashboard:automation:decision"])
      run!(ctx, "Role", [ask("ask", "For the publishers")])
      view = open(log_in(build_conn_for_host(), person))
      assert titles(view) == []
      ref = watch_telemetry([LivePage.settled_event()])

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: person.id, role: :publisher},
        ctx.opts
      )

      assert_receive {_event, ^ref, _measurements, %{page: Index}}
      render_async(view)
      assert titles(view) == ["For the publishers"]
    end

    test "a site's full admin sees every card of their site with no Automation grant, and Assigned to me",
         ctx do
      full = person!(ctx.site.id, ["admin:dashboard:*"])
      run!(ctx, "Theirs", [asked("ask", "For the admin", ["user:" <> full.id])])
      run!(ctx, "Role", [ask("ask", "For the publishers")])
      other = other_site!(ctx)
      run!(other, "Elsewhere", [asked("ask", "Another site's", ["user:" <> full.id])])

      view = open(log_in(build_conn_for_host(), full))

      assert titles(view) == ["For the admin", "For the publishers"]
      assert has_element?(view, "[data-testid=deck-tabs-waiting]", "2")
      refute has_element?(view, "[data-testid=deck-picks]")
      refute has_element?(view, "[data-testid=card-site]")
      assert has_element?(view, "[data-testid=deck-mine-all][aria-current=true]")

      view |> element("[data-testid=deck-mine-mine]") |> render_click()
      assert_patch(view, Index.address(%{"mine" => "1", "tab" => "waiting"}))
      render_async(view)

      assert titles(view) == ["For the admin"]
      assert has_element?(view, "[data-testid=deck-tabs-waiting]", "1")
      assert has_element?(view, "[data-testid=deck-mine-mine][aria-current=true]")

      view |> element("[data-testid=deck-mine-all]") |> render_click()
      assert_patch(view, Index.address(%{"tab" => "waiting"}))
      render_async(view)
      assert has_element?(view, "[data-testid=chosen-title]", "For the admin")
      approve(view)
      assert render(view) =~ "Approved. The run goes on."
      assert has_element?(view, "[data-testid=chosen-title]", "For the publishers")
      approve(view)
      assert render(view) =~ "Approved. The run goes on."
    end

    test "a master sees each card's site, picks a site and a workflow, and Assigned to me", ctx do
      master =
        create_admin("m#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      conn = log_in(build_conn_for_host(), master)
      other = other_site!(ctx)

      here = run!(ctx, "Here", [ask("ask", "Approve here")])
      run!(ctx, "Mine", [asked("ask", "Approve mine", ["user:" <> master.id])])
      run!(other, "There", [ask("ask", "Approve there")])

      view = open(conn)
      assert titles(view) == ["Approve here", "Approve mine", "Approve there"]

      for {title, site} <- [{"Approve here", ctx.site.name}, {"Approve there", other.site.name}],
          do: assert(view |> element("[data-testid=deck-card]", title) |> render() =~ site)

      assert has_element?(view, "[data-testid=chosen-site]", ctx.site.name)

      picker = "[id^=search-select-deck-picks-form][id$=-site_id]"
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "site_id"})
      assert has_element?(view, "#{picker} [role=option]", "All sites")
      assert has_element?(view, "#{picker} [role=option]", other.site.name)

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => other.site.id,
        "label" => other.site.name
      })

      assert_patch(view, Index.address(%{"site" => other.site.id, "tab" => "waiting"}))
      render_async(view)
      assert titles(view) == ["Approve there"]
      assert has_element?(view, "[data-testid=deck-tabs-waiting]", "1")
      approve(view)
      assert render(view) =~ "Approved. The run goes on."

      view = open(conn, Index.address(%{"workflow" => here.workflow_id}))
      assert titles(view) == ["Approve here"]

      workflows = "[id^=search-select-deck-picks-form][id$=-workflow_id]"
      view |> element(workflows) |> render_hook("relation_focus", %{"filter" => "workflow_id"})
      assert has_element?(view, "#{workflows} [role=option]", "Here · #{ctx.site.name}")
      assert has_element?(view, "#{workflows} [role=option]", "There · #{other.site.name}")

      view = open(conn, Index.address(%{"mine" => "1", "site" => "not-an-id"}))
      assert titles(view) == ["Approve mine"]
      assert has_element?(view, "[data-testid=deck-tabs-waiting]", "1")
    end

    test "the workflow pick tells one name apart, and offers an archived one only beside its cards",
         ctx do
      master =
        create_admin("w#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      conn = log_in(build_conn_for_host(), master)
      garden = MishkaAutomation.create_project!(%{name: "Garden"}, ctx.opts)
      site = ctx.site.name
      old = run!(ctx, "Order", [ask("ask", "Approve the old")])
      view = open(ctx.conn)
      approve(view)

      MishkaAutomation.Workflow
      |> Ash.get!(old.workflow_id, ctx.opts)
      |> MishkaAutomation.archive_workflow!(%{reason: "Old"}, ctx.opts)

      run!(ctx, "Order", [ask("ask", "Approve the first")])
      assert offered(conn, @path) == ["Order · #{site}"]

      answered = Index.address(%{"tab" => "answered"})
      assert offered(conn, answered) == ["Order (archived) · #{site}", "Order · #{site}"]

      assert offered(conn, Index.address(%{"tab" => "answered", "mine" => "1"})) ==
               ["Order · #{site}"]

      # The other tab of the same page, and an archived one named by an address.
      view = open(conn)
      assert offered(view) == ["Order · #{site}"]
      view |> element("[data-testid=deck-tabs-answered]") |> render_click()
      render_async(view)
      assert offered(view) == ["Order (archived) · #{site}", "Order · #{site}"]

      named = open(conn, Index.address(%{"workflow" => old.workflow_id}))
      assert unmarked(render(named)) =~ "Order (archived) · #{site}"

      run!(ctx, "Order", [ask("ask", "Approve the second")])
      assert offered(conn, @path) == ["Order (2) · #{site}", "Order · #{site}"]

      run!(%{ctx | project: garden}, "Order", [ask("ask", "Approve in the garden")])
      shop = ctx.project.name

      assert offered(conn, @path) ==
               Enum.sort([
                 "Order (2) · #{shop} · #{site}",
                 "Order · #{shop} · #{site}",
                 "Order · Garden · #{site}"
               ])
    end

    # The workflows the deck's Workflow offers at `path`, or on the page `view` as it stands.
    defp offered(%Plug.Conn{} = conn, path), do: conn |> open(path) |> offered()

    defp offered(view) do
      workflows = "[id^=search-select-deck-picks-form][id$=-workflow_id]"
      view |> element(workflows) |> render_hook("relation_focus", %{"filter" => "workflow_id"})

      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#{workflows} [role=option]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
      |> Enum.reject(&(&1 == "All workflows"))
      |> Enum.sort()
    end

    test "a deck narrowed to nothing says what it was narrowed by and leads back to every card",
         ctx do
      full = person!(ctx.site.id, ["admin:dashboard:*"])
      run!(ctx, "Role", [ask("ask", "For the publishers")])
      conn = log_in(build_conn_for_host(), full)

      view = open(conn, Index.address(%{"mine" => "1"}))
      html = render(view)

      assert has_element?(view, "[data-testid=deck-empty]", "Nothing assigned to you")
      assert has_element?(view, "[data-testid=card-none]", "Nothing assigned to you")
      assert has_element?(view, "[data-testid=card-none-icon][data-tone=mute]")
      assert has_element?(view, "[data-testid=lately-empty]", "Nothing assigned to you")

      for unsaid <- ["Nothing waits for you", "Every card is answered", "No run is waiting"],
          do: refute(html =~ unsaid)

      view |> element("[data-testid=deck-empty-everything]") |> render_click()
      assert_patch(view, Index.address(%{"tab" => "waiting"}))
      render_async(view)
      assert titles(view) == ["For the publishers"]

      master =
        create_admin("n#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      other = other_site!(ctx)
      there = run!(other, "There", [ask("ask", "Approve there")])
      picks = %{"site" => ctx.site.id, "workflow" => there.workflow_id}
      view = open(log_in(build_conn_for_host(), master), Index.address(picks))

      assert has_element?(
               view,
               "[data-testid=deck-empty]",
               "No card matches this site and workflow"
             )

      refute render(view) =~ "Nothing waits for you"

      view |> element("[data-testid=card-none-everything]") |> render_click()
      assert_patch(view, Index.address(%{"tab" => "waiting"}))
      render_async(view)
      assert titles(view) == ["Approve there", "For the publishers"]
    end

    test "the picks and Assigned to me add no query to the deck", ctx do
      master =
        create_admin("q#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      here = run!(ctx, "Here", [asked("ask", "Approve here", ["user:" <> master.id])])
      run!(ctx, "Two", [ask("ask", "Approve two")])

      deck = fn picks -> Index.deck(master, nil, "waiting", nil, 0, picks) end
      {%{cards: [_, _], sites: sites}, plain} = queries(fn -> deck.(%{}) end)

      picks = %{"site" => ctx.site.id, "workflow" => here.workflow_id, "mine" => "1"}
      {%{cards: [_one]}, picked} = queries(fn -> deck.(picks) end)

      assert sites == %{ctx.site.id => ctx.site.name}
      assert length(picked) == length(plain)
    end
  end

  test "an alert's card shows its words and the log it came from, and Approve closes it", ctx do
    alert =
      MishkaAutomation.create_alert!(
        %{
          name: "Shop 401",
          level: "error",
          more_than: 2,
          within: 5,
          people: [ctx.admin.id],
          deliver: ["card"]
        },
        ctx.opts
      )

    link = MishkaAutomationWeb.Routes.control_path(%{"q" => "401"})

    {:ok, card} =
      MishkaAutomation.Alert.Deliver.open_card(alert, %{
        title: "Alert: Shop 401",
        body: "3 events in the last 5 min, more than its line of 2.",
        link: link
      })

    {:ok, view, _html} = live(ctx.conn, @path)
    render_async(view)

    assert has_element?(view, "[data-testid=chosen-title]", "Alert: Shop 401")
    assert view |> element("[data-testid=deck-card]", "Shop 401") |> render() =~ "Alert"
    assert has_element?(view, ~s([data-testid=chosen-alert-log][href="#{link}"]))
    refute has_element?(view, "[data-testid=chosen-run]")

    approve(view)
    render_async(view)

    assert Ash.get!(MishkaAutomation.Wait, card.id, ctx.opts).state == :answered
    assert render(view) =~ "Open the log"
    refute render(view) =~ "The run goes on"
  end

  test "an extension's card shows what it asks and its page, and says the extension was told",
       ctx do
    link = "/admin/dashboard/my-shop/orders/1042"
    master = create_user_with_permissions!(["admin:dashboard:*"])
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

    for conn <- [ctx.conn, log_in(build_conn_for_host(), master)] do
      {:ok, card} =
        MishkaAutomation.API.ask_person(%{
          site_id: ctx.site.id,
          extension: "my_shop",
          key: "refund:1042",
          title: "Refund order 1042?",
          question: "The buyer asks for $40 back.",
          asks: ["permission:admin:dashboard:my_shop:refunds"],
          link: link
        })

      {:ok, view, _html} = live(conn, @path)
      render_async(view)
      assert has_element?(view, "[data-testid=chosen-title]", "Refund order 1042?")
      assert has_element?(view, ~s([data-testid=chosen-extension-page][href="#{link}"]))
      refute has_element?(view, "[data-testid=chosen-run]")

      approve(view)
      assert Ash.get!(MishkaAutomation.Wait, card.id, ctx.opts).state == :answered
      assert render(view) =~ "The extension that asked was told."
      refute render(view) =~ "The run goes on"
    end
  end

  # Answers the chosen card and lets its answer show long enough: the page moves on when the
  # `{:settle, id}` of its own timer comes, which a test sends instead of waiting for a clock.
  defp approve(view) do
    view |> element("[data-testid=chosen-approve]") |> render_click()
    settle(view)
  end

  defp reject(view, values) do
    view |> form("[id^=reject-form] form") |> render_submit(%{"form" => values})
    settle(view)
  end

  defp answer_without_settling(view),
    do: view |> element("[data-testid=chosen-approve]") |> render_click()

  # The cards that show their answer now, by the side of the card, and the list's rows.
  defp settling_ids(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=card-settled-pane]")
    |> LazyHTML.attribute("data-card")
  end

  defp settle(view) do
    for id <- settling_ids(view), do: send(view.pid, {:settle, id})
    for id <- settling_ids(view), do: send(view.pid, {:folded, id})
    html = view |> settled() |> render()

    # The next card came by itself: its moment of guard is over once the page's own message comes.
    for id <- chosen_ids(html), do: send(view.pid, {:card_guard_over, id})
    render(view)
  end

  defp card!(ctx, id),
    do: Ash.get!(MishkaAutomation.Wait, id, tenant: ctx.site.id, authorize?: false)

  defp chosen_ids(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=chosen-card]")
    |> LazyHTML.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "chosen-", ""))
  end

  defp card_id(view) do
    [_, id] = Regex.run(~r/id="answer-([0-9a-f-]{36})"/, render(view))
    id
  end

  describe "a level card with checks not on record" do
    setup ctx do
      %{workflow: workflow} =
        MishkaAutomation.Test.Factory.live_workflow(%{"type" => "manual"},
          site: ctx.site,
          admin: ctx.admin
        )

      for number <- 1..MishkaAutomation.Workflow.Trust.rule(nil).runs do
        MishkaAutomation.Repo.query!(
          """
          INSERT INTO mishka_automation_runs (site_id, workflow_id, state, sandbox, number, inserted_at, updated_at)
          VALUES ($1, $2, 'succeeded', false, $3, clock_timestamp() AT TIME ZONE 'UTC', clock_timestamp() AT TIME ZONE 'UTC')
          """,
          [Ecto.UUID.dump!(ctx.site.id), Ecto.UUID.dump!(workflow.id), number]
        )
      end

      %{workflow: workflow}
    end

    defp ask_level!(workflow, admin) do
      fresh =
        Ash.get!(MishkaAutomation.Workflow, workflow.id,
          tenant: workflow.site_id,
          authorize?: false
        )

      {:ok, _asked} =
        MishkaAutomation.Scope.update(
          fresh,
          :ask_level,
          %{to_id: admin.id, reason: "Calm weeks"},
          admin
        )
    end

    defp level_of(workflow),
      do:
        Ash.get!(MishkaAutomation.Workflow, workflow.id,
          tenant: workflow.site_id,
          authorize?: false
        ).level

    test "says what approving does only while it waits; once refused it says the level stayed",
         ctx do
      ask_level!(ctx.workflow, ctx.admin)
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      assert has_element?(view, "[data-testid=chosen-trust]", "Approving raises it one level")

      [card] =
        MishkaAutomation.Wait
        |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and purpose == :level)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      answer = %{"answer" => "rejected", "note" => "Not yet", "reason_kind" => "other"}
      {:ok, _refused} = MishkaAutomation.Scope.update(card, :answer, %{answer: answer}, ctx.admin)

      {:ok, view, _html} =
        live(ctx.conn, Index.address(%{"tab" => "answered", "card" => card.id}))

      render_async(view)

      assert has_element?(view, "[data-testid=chosen-trust]", words("Stayed at level 2."))
      refute has_element?(view, "[data-testid=chosen-trust]", "Approving raises it")
    end

    test "a disabled Approve says which line to add before it can be pressed", ctx do
      ask_level!(ctx.workflow, ctx.admin)
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)

      why =
        ~s(Add "Scope, and what stays out", "Failure modes, and how each is caught" and "A tested undo" to approve.)

      assert has_element?(view, "[data-testid=chosen-approve][disabled]")
      assert view |> element("[data-testid=chosen-approve]") |> render() =~ "approve-why-"

      assert view
             |> element("[data-testid=chosen-approve-why]")
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.text()
             |> unmarked()
             |> String.trim() == why

      assert attribute_words(view, "[data-testid=phone-approve]", "title") == [why]
    end

    test "a refused level card's toast says the level stayed, never that a run stopped", ctx do
      ask_level!(ctx.workflow, ctx.admin)
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)

      view |> element("[data-testid=chosen-reject]") |> render_click()

      view
      |> form("[id^=reject-form] form")
      |> render_submit(%{"form" => %{"reason_kind" => "not_now", "note" => "Not yet"}})

      assert unmarked(render(view)) =~
               "Refused. It stays at level 2, and the reason is in the ledger."

      refute unmarked(render(view)) =~ "The run was stopped"
      assert level_of(ctx.workflow) == 2
    end

    test "says what is missing, and Raise anyway raises it once a reason is given", ctx do
      ask_level!(ctx.workflow, ctx.admin)
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)

      assert has_element?(view, "[data-testid=chosen-missing]", "Still missing: ")
      view |> element("[data-testid=chosen-approve-anyway]") |> render_click()
      assert has_element?(view, "[data-role=admin-question-reason]")
      assert has_element?(view, "[data-role=admin-question][data-tone=danger]")
      assert render(view) =~ "The history keeps your reason and these lines."

      view |> form("[data-role=admin-question] form", %{"reason" => ""}) |> render_submit()
      assert has_element?(view, "[data-role=admin-question-reason]")
      assert level_of(ctx.workflow) == 2

      view
      |> form("[data-role=admin-question] form", %{"reason" => "Watched by hand this week"})
      |> render_submit()

      assert level_of(ctx.workflow) == 3
      assert unmarked(render(view)) =~ "Approved. The workflow is raised to level 3."
      refute unmarked(render(view)) =~ "The run goes on."

      assert [%{kind: :raised, anyway: "Watched by hand this week"}] =
               MishkaAutomation.LevelChange
               |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and kind == :raised)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end
  end

  describe "an answer shows before the page moves on" do
    test "Approve turns the card green in the list, then it leaves and the next one opens, labelled",
         ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      answer_without_settling(view)

      assert has_element?(view, "[data-testid=card-settled-pane][data-kind=approved]")
      assert has_element?(view, "[data-testid=card-settled-words]", "Approved. The run goes on.")
      assert has_element?(view, "[data-role=gervaz-toast][data-tone=ok]")

      assert has_element?(
               view,
               "[data-testid=card-settled-pane] [data-testid=card-settled-icon][data-tone=ok]"
             )

      assert has_element?(view, "#row-#{first_id} [data-testid=card-settled-icon][data-tone=ok]")

      assert has_element?(
               view,
               "#row-#{first_id}[data-settled=approved] [data-testid=card-settled]",
               "Approved"
             )

      refute has_element?(view, "#fold-#{first_id}")
      assert has_element?(view, "#card-#{first_id}.bg-\\[\\#edf7f1\\]")
      refute has_element?(view, "[data-testid=chosen-title]")
      refute has_element?(view, "#row-#{second_id}[data-settled]")
      assert deck_ids(view) == [first_id, second_id]

      send(view.pid, {:settle, first_id})
      assert_patch_kind(view, address("waiting", second_id), :replace)
      render_async(view)

      assert has_element?(view, "#row-#{first_id}[data-settled=approved] #fold-#{first_id}")
      assert deck_ids(view) == [first_id, second_id]

      send(view.pid, {:folded, first_id})
      _ = render(view)

      assert deck_ids(view) == [second_id]
      refute has_element?(view, "[data-testid=card-settled-pane]")
      assert has_element?(view, "[data-testid=chosen-title]", "Approve the second post")

      assert has_element?(
               view,
               "[data-testid=arrived-note] [data-testid=arrived-position]",
               words("Next waiting card · 1 of 1")
             )

      assert has_element?(view, "[data-testid=arrived-site]", ctx.site.name)
      refute has_element?(view, "[data-testid=arrived-other-site]")
    end

    test "one press answers one card: the next one cannot be answered in its first moment", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      assert has_element?(view, "[data-testid=chosen-approve]:not([disabled])")
      answer_without_settling(view)
      send(view.pid, {:settle, first_id})
      assert_patch_kind(view, address("waiting", second_id), :replace)
      render_async(view)

      assert has_element?(view, "[data-testid=chosen-title]", "Approve the second post")
      assert has_element?(view, "[data-testid=chosen-approve][disabled]")
      assert has_element?(view, "#phone-bar-#{second_id} [data-testid=phone-approve][disabled]")

      # A press that reaches the server all the same answers nothing, nor does a late second
      # press on the first card.
      second = card!(ctx, second_id)
      press = %{"card" => second_id, "version" => Press.version(second)}
      render_click(view, "approve", press)
      render_click(view, "do_approve", %{"id" => second_id, "version" => press["version"]})
      render_click(view, "approve", %{press | "card" => first_id})
      assert card!(ctx, second_id).state == :open

      # An older card's guard ending does not open this one.
      send(view.pid, {:card_guard_over, first_id})
      _ = render(view)
      assert has_element?(view, "[data-testid=chosen-approve][disabled]")

      send(view.pid, {:card_guard_over, second_id})
      _ = render(view)
      assert has_element?(view, "[data-testid=phone-approve]:not([disabled])")
      answer_without_settling(view)
      assert card!(ctx, second_id).state == :answered
    end

    test "a card that takes the place of one that ended is guarded too", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      ctx |> card!(first_id) |> Ash.Changeset.for_update(:close) |> Ash.update!(authorize?: false)
      _ = render(view)

      assert has_element?(view, "#chosen-#{second_id} [data-testid=chosen-approve][disabled]")
      send(view.pid, {:card_guard_over, second_id})
      _ = render(view)
      assert has_element?(view, "[data-testid=chosen-approve]:not([disabled])")
    end

    test "an answer to a card that is not what the person read is refused", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [id] = deck_ids(view)

      card = card!(ctx, id)
      Ash.Seed.update!(card, %{decision: Map.put(card.decision, "subject", "Something else")})
      view |> element("[data-testid=chosen-approve]") |> render_click()

      assert render(view) =~ "This card changed while you read it. Read it again, then answer."
      assert has_element?(view, "[data-testid=chosen-subject]", "Something else")
      assert card!(ctx, id).state == :open

      view |> element("[data-testid=chosen-approve]") |> render_click()
      assert card!(ctx, id).state == :answered
    end

    test "Reject shows rose, with the words of the refusal", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      # The refusal's words ask to be shared, on a card of its own that names who holds the
      # permission. The next one is the publisher's, whose role this person has in the project.
      {:ok, view, _html} = live(log_in(build_conn_for_host(), ctx.admin), @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      view |> element("[data-testid=chosen-reject]") |> render_click()

      view
      |> form("[id^=reject-form] form")
      |> render_submit(%{"form" => %{"reason_kind" => "not_now", "note" => "Not this week."}})

      assert has_element?(view, "[data-testid=card-settled-pane][data-kind=rejected]")
      assert has_element?(view, "#row-#{first_id}[data-settled=rejected]", "Rejected")
      assert has_element?(view, "#card-#{first_id}.bg-\\[\\#fbeef1\\]")
      assert has_element?(view, "[data-testid=card-settled-words]", "Rejected.")
      assert has_element?(view, "[data-role=gervaz-toast][data-tone=error]")
      refute has_element?(view, "[data-role=gervaz-toast][data-tone=ok]")

      assert has_element?(
               view,
               "[data-testid=card-settled-pane] [data-testid=card-settled-icon][data-tone=bad]"
             )

      assert has_element?(view, "#row-#{first_id} [data-testid=card-settled-icon][data-tone=bad]")

      settle(view)
      assert_patch_kind(view, address("waiting", second_id), :replace)
    end

    test "the next card is the one of the same workflow first, then the same site", ctx do
      first = run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Other flow", [ask("ask", "Approve another flow")])
      start_run!(%{workflow_id: first.workflow_id}, ctx.opts)
      drain()

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, _other_id, same_flow_id] = deck_ids(view)

      answer_without_settling(view)
      send(view.pid, {:settle, first_id})

      assert_patch_kind(view, address("waiting", same_flow_id), :replace)
    end

    test "the next card is the one of the same run before another of its workflow", ctx do
      run = run!(ctx, "Two asks", two_asks(), two_pipes())
      start_run!(%{workflow_id: run.workflow_id}, ctx.opts)
      drain()

      view = open(ctx.conn)
      first_id = card_of(view, run)
      view = open(ctx.conn, address("waiting", first_id))
      answer_without_settling(view)
      drain_and_see(view)
      send(view.pid, {:settle, first_id})

      assert_patch_kind(view, address("waiting", card_of(view, run)), :replace)
    end

    test "a run that asks again a moment later gets its place back", ctx do
      {view, run, other_id} = moved_on_too_early(ctx)
      drain_and_see(view)

      second_id = card_of(view, run)
      assert_patch_kind(view, address("waiting", second_id), :replace)
      render_async(view)
      assert has_element?(view, "[data-testid=arrived-note][data-card='#{second_id}']")
      assert has_element?(view, "[data-testid=chosen-approve][disabled]")

      # A second press is no yes to it, and a press meant for the card that left is one to that card.
      yes = &%{"card" => &1, "version" => Press.version(card!(ctx, &1))}
      render_click(view, "approve", yes.(second_id))
      assert card!(ctx, second_id).state == :open
      render_click(view, "approve", yes.(other_id))
      assert {card!(ctx, other_id).state, card!(ctx, second_id).state} == {:answered, :open}
    end

    test "a run that asks again leaves alone who pressed something meanwhile", ctx do
      {view, _run, other_id} = moved_on_too_early(ctx)
      view |> element("#card-#{other_id}") |> render_click()
      render_async(view)
      drain_and_see(view)

      assert has_element?(view, "[data-testid=chosen-title]", "Approve another flow")
    end

    test "a run that asks again much later stays in the list", ctx do
      {view, _run, other_id} = moved_on_too_early(ctx)
      send(view.pid, {:let_run_go, other_id})
      drain_and_see(view)

      assert has_element?(view, "[data-testid=chosen-title]", "Approve another flow")
      assert length(deck_ids(view)) == 2
    end

    defp two_asks,
      do: [ask("one", "Approve the first step"), ask("two", "Approve the second step")]

    defp two_pipes, do: [%{"from" => "one", "to" => "two", "on" => "approved"}]

    # The first step of a run answered, and the page on another workflow's card before the run asks
    # for its second.
    defp moved_on_too_early(ctx) do
      run = run!(ctx, "Two asks", two_asks(), two_pipes())
      run!(ctx, "Other flow", [ask("ask", "Approve another flow")])

      view = open(ctx.conn)
      [first_id, other_id] = deck_ids(view)
      answer_without_settling(view)
      send(view.pid, {:settle, first_id})
      send(view.pid, {:folded, first_id})
      assert_patch_kind(view, address("waiting", other_id), :replace)
      render_async(view)

      {view, run, other_id}
    end

    defp drain_and_see(view) do
      ref = watch_telemetry([LivePage.settled_event()])
      drain()
      assert_receive {_event, ^ref, _measurements, %{page: Index}}
      settled(view)
    end

    defp card_of(view, run) do
      open_ids =
        MishkaAutomation.Wait
        |> Ash.Query.filter(run_id == ^run.id and state == :open)
        |> Ash.read!(authorize?: false, tenant: run.site_id)
        |> Enum.map(& &1.id)

      Enum.find(deck_ids(view), &(&1 in open_ids))
    end

    test "a master reads the next card's site, and a card of the same site comes before another site's",
         ctx do
      master =
        create_admin("m#{System.unique_integer([:positive])}@example.com", nil, [
          "admin:dashboard:automation:*"
        ])

      other = other_site!(ctx)
      run!(ctx, "Here", [ask("ask", "Approve here")])
      run!(other, "There", [ask("ask", "Approve there")])
      run!(ctx, "Here again", [ask("ask", "Approve here again")])

      view = open(log_in(build_conn_for_host(), master))
      [here_id, there_id, again_id] = deck_ids(view)

      answer_without_settling(view)
      send(view.pid, {:settle, here_id})
      send(view.pid, {:folded, here_id})
      assert_patch_kind(view, address("waiting", again_id), :replace)
      render_async(view)

      assert has_element?(view, "[data-testid=chosen-title]", "Approve here again")
      assert has_element?(view, "[data-testid=arrived-site]", ctx.site.name)
      refute has_element?(view, "[data-testid=arrived-other-site]")

      send(view.pid, {:card_guard_over, again_id})
      _ = render(view)
      answer_without_settling(view)
      send(view.pid, {:settle, again_id})
      send(view.pid, {:folded, again_id})
      assert_patch_kind(view, address("waiting", there_id), :replace)
      render_async(view)

      assert has_element?(view, "[data-testid=arrived-site]", other.site.name)
      assert has_element?(view, "[data-testid=arrived-other-site]", "Another site")
    end

    test "the last card leaves a calm Nothing waiting with a way back", ctx do
      run!(ctx, "Only", [ask("ask", "Approve the only post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [only_id] = deck_ids(view)

      answer_without_settling(view)
      send(view.pid, {:settle, only_id})
      send(view.pid, {:folded, only_id})
      assert_patch_kind(view, @path <> "?tab=waiting", :replace)
      render_async(view)

      assert deck_ids(view) == []
      assert has_element?(view, "[data-testid=card-none][data-arrived=empty]", "Nothing waiting")
      assert has_element?(view, "[data-testid=card-none-icon][data-tone=ok]")
      assert has_element?(view, "[data-testid=card-none-switch]", "See what was answered")
      refute has_element?(view, "[data-testid=arrived-note]")
    end

    test "an answer that is refused stays on the card, shows the error and never moves on", ctx do
      ended = run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)

      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^ended.id)
      |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)
      |> Ash.Seed.update!(%{state: :expired, until: DateTime.add(DateTime.utc_now(), -60)})

      answer_without_settling(view)

      assert settling_ids(view) == []
      refute has_element?(view, "[data-settled]")
      assert has_element?(view, "[data-testid=chosen-title]", "Approve the first post")

      assert has_element?(
               view,
               "[data-role=gervaz-toast][data-tone=error]",
               words("This card ended with no answer.")
             )

      assert deck_ids(view) == [first_id, second_id]
      refute_received {:settle, _id}
    end

    test "an answer given by someone else shows the same state in the list, then goes", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [first_id, second_id] = deck_ids(view)
      {:ok, [first | _]} = MishkaAutomation.deck_waiting(ctx.opts)
      assert first.id == first_id

      other = person!(ctx.site.id, ["admin:dashboard:*"])
      other_opts = [actor: other, tenant: ctx.site.id]
      {:ok, _} = MishkaAutomation.answer_wait(first, %{"answer" => "approved"}, other_opts)
      settled(view)

      assert has_element?(view, "#row-#{first_id}[data-settled=approved]", "Approved")
      assert has_element?(view, "[data-testid=card-settled-pane][data-kind=approved]")
      assert has_element?(view, "[data-testid=card-settled-words]", words("Approved by"))
      assert has_element?(view, "[data-testid=deck-card]", "Approve the second post")

      who = MishkaAutomation.People.display(other)
      assert toasts(view) == [~s(#{who} answered "Approve the first post": Approved.)]

      send(view.pid, {:settle, first_id})
      assert_patch_kind(view, address("waiting", second_id), :replace)
      send(view.pid, {:folded, first_id})
      render_async(view)

      assert deck_ids(view) == [second_id]
      assert has_element?(view, "[data-testid=arrived-note]")
    end

    # A master's answer is kept without their name, so it reads "A master" to every window.
    for {name, who, said} <- [
          {"the site admin", :site_admin,
           ~s(You answered "Approve the first post" somewhere else: Approved.)},
          {"a master", :master, ~s(A master answered "Approve the first post": Approved.)}
        ] do
      test "a card answered in another window of #{name} says so in this one, once", ctx do
        run!(ctx, "First", [ask("ask", "Approve the first post")])
        run!(ctx, "Second", [ask("ask", "Approve the second post")])
        [here, there] = for _window <- 1..2, do: live_deck(conn_of(ctx, unquote(who)))

        answer_without_settling(there)
        settled(here)

        assert toasts(here) == [unquote(said)]
        refute unquote(said) in toasts(there)
      end
    end

    defp live_deck(conn) do
      {:ok, view, _html} = live(conn, @path)
      render_async(view)
      view
    end

    defp toasts(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=gervaz-toast]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
    end

    test "a Reject form left open says the card was answered, and by whom the reader may see",
         ctx do
      master = create_user_with_permissions!(["*"])
      :ok = AdminSite.keep(master, ctx.site.id)
      acting = AdminSite.acting(master, ctx.site.id)
      other = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)

      conn = log_in(build_conn_for_host(), ctx.admin)

      for {who, said} <- [
            {other, "#{MishkaAutomation.People.display(other)} answered this card already."},
            {acting, "A master answered this card already."},
            {ctx.admin, "You answered this card already."}
          ] do
        run = run!(ctx, "First", [ask("ask", "Approve the first post")])
        [card] = Enum.filter(MishkaAutomation.deck_waiting!(ctx.opts), &(&1.run_id == run.id))

        {:ok, view, _html} = live(conn, address("waiting", card.id))
        render_async(view)
        view |> element("[data-testid=chosen-reject]") |> render_click()
        view |> form("[id^=reject-form] form") |> render_change(%{"form" => %{"note" => "Too"}})
        assert close_reject(view) =~ "Discard your changes?"
        render_click(view, "question_cancel", %{})

        MishkaAutomation.answer_wait!(card, %{"answer" => "approved"},
          actor: who,
          tenant: ctx.site.id
        )

        reject(view, %{"note" => "Too early.", "reason_kind" => "not_now"})
        assert has_element?(view, "[id^=reject-form]", words(said))
        refute has_element?(view, "[id^=reject-form]", "not here any more")
        refute has_element?(view, "[id^=reject-form]", MishkaAutomation.People.display(master))
        refute close_reject(view) =~ "Discard your changes?"
      end
    end

    test "Back asks over a typed Reject form", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      [card] = MishkaAutomation.deck_waiting!(ctx.opts)
      {:ok, view, _html} = live(ctx.conn, address("waiting", card.id))
      render_async(view)
      view |> element("[data-testid=chosen-reject]") |> render_click()
      refute Leaving.armed?(view)
      view |> form("[id^=reject-form] form") |> render_change(%{"form" => %{"note" => "Too"}})

      Leaving.assert_window_held(view, address("answered", nil), "[id^=reject-form] form",
        patch: true
      )
    end

    defp close_reject(view) do
      _sent = render(view)
      render_click(view, "close_window", %{"id" => "reject-window"})
      unmarked(render(view))
    end

    test "a card answered elsewhere that is not the open one just turns and leaves", ctx do
      run!(ctx, "First", [ask("ask", "Approve the first post")])
      run!(ctx, "Second", [ask("ask", "Approve the second post")])

      {:ok, view, _html} = live(ctx.conn, @path)
      render_async(view)
      [_first_id, second_id] = deck_ids(view)
      {:ok, [_first, second]} = MishkaAutomation.deck_waiting(ctx.opts)
      assert second.id == second_id

      {:ok, _} = MishkaAutomation.answer_wait(second, %{"answer" => "approved"}, ctx.opts)
      settled(view)

      assert has_element?(view, "#row-#{second_id}[data-settled=approved]")
      refute has_element?(view, "[data-testid=card-settled-pane]")
      assert toasts(view) == []

      send(view.pid, {:settle, second_id})
      _ = render(view)
      assert has_element?(view, "#row-#{second_id} #fold-#{second_id}")

      send(view.pid, {:folded, second_id})
      _ = render(view)

      refute has_element?(view, "#row-#{second_id}")
      assert has_element?(view, "[data-testid=chosen-title]", "Approve the first post")
      refute has_element?(view, "[data-testid=arrived-note]")
    end
  end

  describe "whose defaults the reminders window sets" do
    test "is said before the save: every site's, the site a master picked, or one's own", ctx do
      master = create_user_with_permissions!(["*"])
      window = "#rules-window"
      own = &live(log_in(build_conn_for_host(), &1), @path)

      {:ok, view, _html} = own.(master)
      assert has_element?(view, window, "sets the defaults of every site")
      refute has_element?(view, window, "this site")

      :ok = AdminSite.keep(master, ctx.site.id)
      {:ok, view, _html} = own.(master)

      assert view |> element(window) |> render() |> unmarked() =~
               "every card on #{ctx.site.name}."

      {:ok, view, _html} = own.(ctx.admin)
      assert has_element?(view, window, "every card on this site")
    end
  end

  describe "an agent's card about a document" do
    @project_tool "automation:project:update"

    defp hub_card!(ctx, about, acts_as \\ nil, more \\ %{}) do
      acts_as = acts_as || ctx.admin

      decision = %{
        "kind" => "approval",
        "title" => "Claude Code wants to change the page “Home”",
        "tool" => "builder:document:apply",
        "card_class" => "hub",
        "agent" => "claude-code-builder-9f71",
        "about" => about,
        "acts_as" => acts_as.id,
        "answered_by" => ["user:" <> acts_as.id]
      }

      decision = Map.merge(decision, more)

      MishkaAutomation.Wait
      |> Ash.Changeset.for_create(
        :open_hub,
        %{
          decision: decision,
          title: decision["title"],
          asked: ["user:" <> acts_as.id],
          until: DateTime.add(DateTime.utc_now(), 3600, :second)
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()
    end

    test "names its tool's key under the title, in the list and on the open card", ctx do
      card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()})
      {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
      render_async(view)

      for place <- ["deck-card", "chosen-head"] do
        assert has_element?(
                 view,
                 "[data-testid=#{place}] [data-testid=card-tool-key]",
                 "builder:document:apply"
               )
      end
    end

    test "says the name of a record it names by id, and its button still takes the answer", ctx do
      id = ctx.project.id

      more = %{
        "tool" => "automation:workflow:create",
        "body" => "Project id: #{id}",
        "look" => %{
          "label" => "What it hands the tool",
          "rows" => [%{"name" => "Project id", "value" => id}]
        }
      }

      card = hub_card!(ctx, %{}, ctx.admin, more)
      {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
      render_async(view)

      named = "Project id: #{ctx.project.name} (#{id})"
      assert has_element?(view, "[data-testid=chosen-body]", named)

      view |> element("[data-testid=chosen-look]") |> render_click()
      assert has_element?(view, "[data-testid=drawer-look]", "#{ctx.project.name} (#{id})")

      view |> element("[data-testid=chosen-approve]") |> render_click()
      render_async(view)

      assert %{state: :answered} =
               Ash.get!(MishkaAutomation.Wait, card.id, authorize?: false, tenant: ctx.site.id)
    end

    test "of a change shows what the record holds now, changed since the agent asked", ctx do
      Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@project_tool), :ask)
      args = %{"id" => ctx.project.id, "input" => %{"name" => "Store"}}

      agent =
        MishkaAutomation.Test.HubLua.caller(ctx.admin, ctx.site.id,
          group: "all",
          read_only: false
        )

      assert {:asked, %{card: card}} = MishkaAutomation.Hub.Call.run(agent, @project_tool, args)

      ctx.project
      |> Ash.Changeset.for_update(:update, %{name: "Market"}, ctx.opts)
      |> Ash.update!()

      {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card)

      # Drawing the card again is a change the page hears while it reads: it reads once more.
      settled(view)
      body = view |> element("[data-testid=chosen-body]") |> render() |> unmarked()

      assert has_element?(
               view,
               "[data-testid=chosen-since]",
               "Changed since this was asked: name"
             )

      assert body =~ "as it is now: Market"
      refute body =~ ctx.project.name

      assert %{state: :open} =
               Ash.get!(MishkaAutomation.Wait, card, authorize?: false, tenant: ctx.site.id)
    end

    test "a workflow's card names the key of its one tool, and a card of several or none shows none" do
      key = &rendered_to_string(ToolKey.line(%{decision: &1, __changed__: nil}))
      calls = &%{"calls" => for(name <- &1, do: %{"name" => name})}

      assert key.(calls.(["blog:tag:create"])) =~ "blog:tag:create"
      refute key.(calls.(["blog:tag:create", "blog:tag:update"])) =~ "blog:tag"
      refute key.(%{"title" => "Approve the post"}) =~ "card-tool-key"
    end

    test "opens the document's editor in a new tab from an icon", ctx do
      id = Ecto.UUID.generate()
      link = "/admin/dashboard/runtime/builder/page/" <> id
      card = hub_card!(ctx, %{"id" => id, "section" => "page", "link" => link})

      {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
      render_async(view)

      assert has_element?(
               view,
               ~s([data-testid=chosen-editor][href="#{link}"][target="_blank"][rel=noopener][aria-label="Open it in its editor, in a new tab"])
             )
    end

    defp asked_ago!(card, hours),
      do: Ash.Seed.update!(card, %{inserted_at: DateTime.add(DateTime.utc_now(), -hours, :hour)})

    defp agent_writes!(card, action, words) do
      card
      |> Ash.Changeset.for_update(action, Map.put(words, :agent, "Claude Code"),
        tenant: card.site_id,
        authorize?: false
      )
      |> Ash.update!()
    end

    test "shows a line its agent adds while it is read, and a press on what was read before is held",
         ctx do
      card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()})
      {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
      render_async(view)
      refute has_element?(view, "[data-testid=card-lines]")

      agent_writes!(card, :agent_add_line, %{line: "It is due <b>today</b>."})
      assert render(view) =~ "It is due &lt;b&gt;today&lt;/b&gt;."
      assert has_element?(view, "[data-testid=card-lines] [data-testid=card-line]", "Claude Code")

      # The version of the card before the line, as a button pressed in that moment sends it.
      render_click(view, "approve", %{
        "card" => card.id,
        "version" => to_string(Press.version(card))
      })

      assert render(view) =~ Press.changed_text()
      assert Ash.reload!(card, authorize?: false).state == :open

      approve(view)
      assert Ash.reload!(card, authorize?: false).state == :answered
    end

    test "leaves the deck when its agent takes it back, and Expired says who and why", ctx do
      master = create_admin("m#{System.unique_integer([:positive])}@example.com", nil, ["*"])
      why = "The invoice was cancelled meanwhile."

      for {conn, person} <- [
            {ctx.conn, ctx.admin},
            {log_in(build_conn_for_host(), master), master}
          ] do
        card = ctx |> hub_card!(%{"id" => Ecto.UUID.generate()}, person) |> asked_ago!(2)
        {:ok, view, _html} = live(conn, @path)
        render_async(view)
        assert has_element?(view, "#row-#{card.id}")

        agent_writes!(card, :agent_take_back, %{why: why})
        said = ~s(Claude Code took this question back: "The invoice was cancelled meanwhile".)
        html = view |> render() |> unmarked() |> String.replace("&quot;", "\"")
        assert html =~ said
        refute has_element?(view, "#row-#{card.id}")
        refute has_element?(view, "[data-testid=chosen-approve]")

        {:ok, view, _html} = live(conn, @path <> "?tab=expired&card=" <> card.id)
        render_async(view)
        assert has_element?(view, "#row-#{card.id} [data-testid=card-kind]", "Taken back")
        assert has_element?(view, "[data-testid=ended-card] [data-testid=drawer-taken-back]")
        refute has_element?(view, "[data-testid=chosen-card]")

        view |> element("#lately-#{card.id}") |> render_click()

        assert has_element?(
                 view,
                 "[data-testid=drawer-taken-back]",
                 "nobody can answer it any more"
               )

        # When it was taken back, not when it was due an hour later.
        assert has_element?(
                 view,
                 "[data-testid=drawer-taken-back]",
                 words("It ended just now, after 2 h.")
               )
      end
    end

    test "of an extension that needs no answer any more says why, with no word of a call", ctx do
      {:ok, card} =
        MishkaAutomation.API.ask_person(%{
          site_id: ctx.site.id,
          extension: "my_shop",
          key: "refund:7",
          title: "Refund order 7?",
          question: "The buyer asks for $40 back.",
          asks: ["user:" <> ctx.admin.id]
        })

      MishkaAutomation.Wait
      |> Ash.get!(card.id, authorize?: false, tenant: ctx.site.id)
      |> asked_ago!(2)

      :ok =
        MishkaAutomation.API.withdraw(
          ctx.site.id,
          "my_shop",
          "refund:7",
          "The order was cancelled"
        )

      {:ok, view, _html} = live(ctx.conn, @path <> "?tab=expired&card=" <> card.id)
      render_async(view)
      assert has_element?(view, "#row-#{card.id} [data-testid=card-kind]", "Not needed any more")
      html = view |> render() |> unmarked()
      assert html =~ "The order was cancelled"
      assert html =~ "Nobody has to answer it any more."
      refute html =~ "The call never ran"

      view |> element("#lately-#{card.id}") |> render_click()

      assert has_element?(
               view,
               "[data-testid=drawer-gone]",
               words("It ended just now, after 2 h.")
             )
    end

    test "names the call, never a run, in its reject form and its answers", ctx do
      master = create_admin("m#{System.unique_integer([:positive])}@example.com", nil, ["*"])

      for {conn, person} <- [
            {ctx.conn, ctx.admin},
            {log_in(build_conn_for_host(), master), master}
          ] do
        card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, person)
        {:ok, view, _html} = live(conn, @path <> "?card=" <> card.id)
        render_async(view)

        view |> element("[data-testid=chosen-reject]") |> render_click()
        assert has_element?(view, "[data-testid=reject-submit]", ~r/^\s*Reject\s*$/)

        assert render(view) =~
                 "The call does not run, and the agent is told no, with your reason."

        reject(view, %{"note" => "Not today.", "reason_kind" => "not_now"})
        html = unmarked(render(view))

        assert html =~
                 "Rejected. The call does not run, and the agent is told no, with your reason."

        refute html =~ "The run was stopped"

        {:ok, view, _html} = live(conn, @path <> "?tab=answered&card=" <> card.id)
        render_async(view)
        assert render(view) =~ "The call did not run, and the agent is told no."

        card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, person)
        {:ok, view, _html} = live(conn, @path <> "?card=" <> card.id)
        render_async(view)
        approve(view)
        html = unmarked(render(view))
        assert html =~ "Approved. The agent may make the call it asked for."
        refute html =~ "The run goes on"
      end
    end

    test "a link to one of another site than the master picked opens it, names its site and answers it",
         ctx do
      picked = automation_site(%{})
      for site <- [picked.site, ctx.site], do: cache_site(site)
      master = create_admin("p#{System.unique_integer([:positive])}@example.com", nil, ["*"])
      :ok = AdminSite.keep(master, picked.site.id)
      conn = log_in(build_conn_for_host(), master)

      link = fn card ->
        {:ok, view, _html} = live(conn, @path <> "?card=" <> card.id)
        render_async(view)
        view
      end

      approved = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, master)
      view = link.(approved)
      assert unmarked(render(view)) =~ "Site: #{ctx.site.name}"
      assert deck_ids(view) == []

      assert view |> element("[data-testid=card-of-another-site]") |> render() |> unmarked() =~
               "This card belongs to #{ctx.site.name}. The list is of #{picked.site.name}, which you picked in the top bar."

      # On All sites, on its own site, and for the site's own admin nothing is said of it.
      card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, ctx.admin)

      for {who, site_id} <- [
            {master, AdminSite.all()},
            {master, ctx.site.id},
            {ctx.admin, nil}
          ] do
        if site_id, do: :ok = AdminSite.keep(who, site_id)
        {:ok, own, _html} = live(log_in(build_conn_for_host(), who), @path <> "?card=" <> card.id)
        render_async(own)
        assert has_element?(own, "[data-testid=chosen-card]")
        refute has_element?(own, "[data-testid=card-of-another-site]")
      end

      :ok = AdminSite.keep(master, picked.site.id)
      view = link.(approved)
      approve(view)

      rejected = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, master)
      view = link.(rejected)
      view |> element("[data-testid=chosen-reject]") |> render_click()
      reject(view, %{"note" => "Not today.", "reason_kind" => "not_now"})

      for {card, answer} <- [{approved, "approved"}, {rejected, "rejected"}] do
        kept =
          Ash.get!(MishkaAutomation.Wait, card.id, authorize?: false, tenant: ctx.site.id)

        assert %{state: :answered, answer: %{"answer" => ^answer}} = kept
        assert kept.answered_by_id == master.id
      end

      waits = hub_card!(Map.merge(ctx, picked), %{"id" => Ecto.UUID.generate()}, master)
      conn = log_in(build_conn_for_host(), ctx.admin)
      {:ok, view, _html} = live(conn, @path <> "?card=" <> waits.id)
      assert view |> render_async() |> unmarked() =~ "This card is not here"
    end

    test "one that acts as a master is read, never answered, by the site's admin", ctx do
      master = create_admin("m#{System.unique_integer([:positive])}@example.com", nil, ["*"])

      full =
        create_admin("f#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
          "admin:dashboard:*"
        ])

      card = hub_card!(ctx, %{"id" => Ecto.UUID.generate()}, master)

      {:ok, view, _html} = live(log_in(build_conn_for_host(), full), @path <> "?card=" <> card.id)
      render_async(view)

      assert has_element?(
               view,
               "[data-testid=chosen-locked]",
               "Only a master can answer this one: the agent asks as somebody who is not of this site."
             )

      refute has_element?(view, "[data-testid=chosen-approve]")
      refute has_element?(view, "[data-testid=chosen-reject]")
      refute has_element?(view, "[data-testid=chosen-give]")
      refute has_element?(view, "[data-testid=phone-bar]")

      render_click(view, "approve", %{"id" => card.id, "version" => Press.version(card)})

      assert render(view) =~
               "Only a master can answer this one: the agent asks as somebody who is not of this site."

      assert Ash.get!(MishkaAutomation.Wait, card.id, authorize?: false, tenant: ctx.site.id).state ==
               :open

      {:ok, view, _html} =
        live(log_in(build_conn_for_host(), master), @path <> "?card=" <> card.id)

      render_async(view)

      refute has_element?(view, "[data-testid=chosen-locked]")
      approve(view)

      assert Ash.get!(MishkaAutomation.Wait, card.id, authorize?: false, tenant: ctx.site.id).state ==
               :answered
    end

    test "an address off the site, or none, draws no icon", ctx do
      for about <- [%{"id" => "x", "link" => "//evil.example/x"}, %{"id" => "y"}, nil] do
        card = hub_card!(ctx, about)
        {:ok, view, _html} = live(ctx.conn, @path <> "?card=" <> card.id)
        render_async(view)
        assert has_element?(view, "[data-testid=chosen-card]")
        refute has_element?(view, "[data-testid=chosen-editor]")
      end
    end
  end

  describe "a card that shows a note" do
    setup ctx do
      {:ok, memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
      %{memory: memory}
    end

    # A note of the project that asks to be shared with the site, and the card it asks on.
    defp asks_to_share!(ctx) do
      note =
        note!(ctx.memory,
          title: "Refunds",
          text: "Refunds take ten days.",
          scope: :project,
          project_id: ctx.project.id,
          actor: ctx.admin
        )

      request =
        MishkaAutomation.KnowledgeShareRequest
        |> Ash.Changeset.for_create(
          :ask,
          %{note_id: note.id, to_scope: :site, why: "More runs need it."},
          ctx.opts
        )
        |> Ash.create!()

      {note, request.card_id}
    end

    # Who may share it: the site's admin, a master on every site, and one who picked the site.
    defp sharers(ctx) do
      picked = create_user_with_permissions!(["*"])
      :ok = AdminSite.keep(picked, ctx.site.id)

      [ctx.conn] ++
        for master <- [create_user_with_permissions!(["*"]), picked],
            do: log_in(build_conn_for_host(), master)
    end

    defp press(view) do
      view |> element("[data-testid=chosen-approve]") |> render_click()
      render_async(view)
    end

    test "a yes to sharing it goes through, for the site's admin and a master", ctx do
      for conn <- sharers(ctx) do
        {note, card} = asks_to_share!(ctx)
        view = open(conn, @path <> "?card=" <> card)
        assert has_element?(view, "[data-testid=chosen-card]", "Refunds take ten days.")

        refute press(view) =~ "This card changed while you read it"
        assert card!(ctx, card).answer_kind == :approved
        assert Ash.reload!(note, authorize?: false, tenant: ctx.site.id).scope == :site
      end
    end

    test "a yes to a note edited since it was read answers nothing and shows the text of now",
         ctx do
      for conn <- sharers(ctx) do
        {note, card} = asks_to_share!(ctx)
        view = open(conn, @path <> "?card=" <> card)

        note
        |> Ash.Changeset.for_update(:edit, %{text: "Refunds take twelve days."}, ctx.opts)
        |> Ash.update!()

        assert press(view) =~ "This card changed while you read it. Read it again, then answer."
        assert card!(ctx, card).state == :open
        assert has_element?(view, "[data-testid=chosen-card]", "Refunds take twelve days.")

        press(view)
        assert card!(ctx, card).answer_kind == :approved
      end
    end

    test "a yes before a Keep a note step goes through, for the site's admin and a master", ctx do
      keep = %{
        "id" => "keep",
        "group" => "keep",
        "type" => "knowledge.save",
        "name" => "Keep",
        "settings" => %{"title" => "Order", "text" => "The order came."}
      }

      draft = %{
        "meta" => %{"name" => "Keeps"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "keep", "name" => "Keep"}],
        "steps" => [keep],
        "pipes" => []
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(ctx.opts)
        |> at_level!(1)

      for conn <- sharers(ctx) do
        run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
        drain()

        card =
          ctx.opts |> MishkaAutomation.list_waits!() |> Enum.find(&(&1.run_id == run.id))

        view = open(conn, @path <> "?card=" <> card.id)
        assert has_element?(view, "[data-testid=chosen-card]", "The order came.")
        press(view)
        assert card!(ctx, card.id).answer_kind == :approved
      end
    end
  end
end
