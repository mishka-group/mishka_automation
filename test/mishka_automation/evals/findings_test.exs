# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.FindingsTest do
  @moduledoc """
  What the checks of a live step find (#337): the same problem of the same record is one finding, what
  was there before its check is known and stops nothing, what a run writes anew is new every time,
  and a security check's finding takes two people.
  """
  # The stand-in blog is the node's.
  use MishkaAutomation.Test.Case, async: false

  doctest MishkaAutomation.Evals.Findings

  require Ash.Query

  alias MishkaAutomation.{CheckPack, Finding, RunEvent, Scope, StepCheck, Wait}
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Test.BlogDesk

  @bare ~s(<p>Mugs.</p><img src="/mug.webp">)
  @fine ~s(<p>Mugs.</p><img src="/mug.webp" alt="A blue mug">)
  @read "blog:blog_post:read"

  setup :automation_site

  setup %{site: site} do
    BlogDesk.install!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    %{admin: admin, project: create_project!(actor: admin, tenant: site.id)}
  end

  defp step(id, type, settings, checks \\ []),
    do: %{
      "id" => id,
      "group" => id,
      "type" => type,
      "name" => "The #{id}",
      "settings" => settings,
      "checks" => checks
    }

  defp reads(checks), do: step("read", "cms.tool_call", %{"tool" => @read, "args" => %{}}, checks)

  defp writes(text, checks),
    do:
      step(
        "write",
        "data.transform",
        %{"set" => %{"text" => text}},
        checks
      )

  defp published!(ctx, first) do
    next = step("after", "flow.log", %{"message" => "Done."})

    draft = %{
      "meta" => %{"name" => "Look at the posts"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(%{"id" => key} <- [first, next], do: %{"key" => key, "name" => key}),
      "steps" => [first, next],
      "pipes" => [%{"from" => first["id"], "to" => "after"}]
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp findings(ctx) do
    Finding |> Ash.Query.sort([:inserted_at, :id]) |> Ash.read!(opts(ctx))
  end

  # What the table of Checks and learning shows under Known.
  defp known(ctx),
    do: Finding |> Ash.Query.for_read(:rows, %{seen: :known}, opts(ctx)) |> Ash.read!()

  defp said_known(ctx, run) do
    RunEvent
    |> Ash.Query.filter(run_id == ^run.id and kind == "check_known")
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Enum.map(&unmarked(&1.message))
  end

  defp card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and state == :open)
    |> Ash.read_one!(opts(ctx))
  end

  # A post of last month, as its id says: the blog shows no time of a post's row.
  defp old!(ctx, title, content) do
    ms = DateTime.utc_now() |> DateTime.add(-30, :day) |> DateTime.to_unix(:millisecond)
    <<_now::48, rest::80>> = Ecto.UUID.dump!(Ash.UUIDv7.generate())
    id = Ecto.UUID.load!(<<ms::48, rest::80>>)
    BlogDesk.post!(ctx.site.id, %{id: id, title: title, content: content})
  end

  defp make!(ctx, name) do
    {:ok, pack} = Scope.create(CheckPack, :make, %{name: name}, ctx.admin, ctx.site.id)
    pack
  end

  defp update!(record, action, params, actor) do
    {:ok, updated} = Scope.update(record, action, params, actor)
    updated
  end

  describe "a record that lasts" do
    test "what stood there before the check is known and stops nothing; a new one stops its run",
         ctx do
      for n <- 1..3, do: old!(ctx, "Old post #{n}", @bare)
      workflow = published!(ctx, reads([%{"check" => "text.alt_text"}]))

      assert run!(ctx, workflow).state == :succeeded
      rows = findings(ctx)
      assert Enum.map(rows, & &1.seen) == [:known, :known, :known]
      assert Enum.sort(Enum.map(rows, & &1.about)) == ["Old post 1", "Old post 2", "Old post 3"]
      assert Enum.all?(rows, & &1.lasting)

      post = BlogDesk.post!(ctx.site.id, %{title: "A new post", content: @bare})
      run = run!(ctx, workflow)
      assert run.state == :waiting
      assert %{decision: %{"review" => "checks"}} = card(ctx, run)

      assert [%{about: "A new post", subject: subject, when_fails: :hold}] =
               Enum.filter(findings(ctx), &(&1.seen == :new))

      assert subject == "record:" <> post.id
    end

    test "met again it is the same finding, worse it stops again, and fixed it is over", ctx do
      post = old!(ctx, "Mugs", @bare)
      workflow = published!(ctx, reads([%{"check" => "text.alt_text"}]))

      for _time <- 1..2, do: assert(run!(ctx, workflow).state == :succeeded)
      assert [%{id: id, seen: :known, times: 1}] = findings(ctx)

      change!(ctx, post, @bare <> ~s(<img src="/cup.webp">))
      assert run!(ctx, workflow).state == :waiting
      assert [%{id: ^id, seen: :new, times: 2}] = findings(ctx)

      change!(ctx, post, @fine)
      assert run!(ctx, workflow).state == :succeeded
      assert [%{id: ^id, state: :over, over_why: :fixed}] = findings(ctx)
    end

    test "a check added to a pack later knows what is older than it", ctx do
      old!(ctx, "Mugs", String.duplicate("long ", 20))
      pack = make!(ctx, "House rules")
      workflow = published!(ctx, reads([Packs.ref(pack.key, "standard")]))
      assert run!(ctx, workflow).state == :succeeded
      assert findings(ctx) == []

      check = %{check: "rule.length", name: "Short", options: %{path: "output", most: 10}}
      update!(pack, :add_check, %{check: check}, ctx.admin)

      assert run!(ctx, workflow).state == :succeeded
      assert [%{seen: :known, check_name: "Short", pack: key}] = findings(ctx)
      assert key == pack.key
    end
  end

  describe "work a run writes anew" do
    test "is new in every run, and over with the answer to its card", ctx do
      workflow = published!(ctx, writes(@bare, [%{"check" => "text.alt_text"}]))
      [first, second] = for _time <- 1..2, do: run!(ctx, workflow)
      assert [%{seen: :new, lasting: false}, %{seen: :new}] = findings(ctx)

      for {run, answer} <- [
            {first, %{"answer" => "approved"}},
            {second, %{"answer" => "rejected", "note" => "It needs its text."}}
          ] do
        ctx |> card(run) |> MishkaAutomation.answer_wait!(answer, opts(ctx))
      end

      drain()
      assert Enum.map(findings(ctx), & &1.over_why) == [:let_through, :stopped]
    end

    test "marked as known, its run goes on; made to block again, it is new", ctx do
      run = run!(ctx, published!(ctx, writes(@bare, [%{"check" => "text.alt_text"}])))
      [finding] = findings(ctx)

      known = update!(finding, :know, %{why: "It is decoration."}, ctx.admin)
      assert %{seen: :known, known_why: "It is decoration.", known_by_id: by} = known
      assert by == ctx.admin.id
      assert Ash.Resource.get_metadata(known, :released) == :released
      drain()
      assert reload(ctx, run).state == :succeeded

      # It stays in the list after its run, and the run's journal says who did it.
      assert [%{seen: :known, known_by_id: ^by, known_why: "It is decoration."}] = known(ctx)
      [line] = said_known(ctx, run)
      assert line =~ "marked \"Image has no alt text\" as known: It is decoration."

      assert %{seen: :new, known_why: nil, known_by_id: nil} =
               update!(known, :block_again, %{}, ctx.admin)
    end

    test "with two new ones the run waits until both are known", ctx do
      checks = [
        %{"check" => "text.alt_text"},
        %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 5}}
      ]

      run = run!(ctx, published!(ctx, writes(@bare, checks)))
      assert [one, two] = findings(ctx)

      one = update!(one, :know, %{why: "Fine."}, ctx.admin)
      assert Ash.Resource.get_metadata(one, :released) == :waits
      assert reload(ctx, run).state == :waiting

      update!(two, :know, %{why: "Fine too."}, ctx.admin)
      drain()
      assert reload(ctx, run).state == :succeeded
    end

    test "a sandbox run writes none", ctx do
      workflow = published!(ctx, writes(@bare, [%{"check" => "text.alt_text"}]))
      start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
      drain()
      assert findings(ctx) == []
    end
  end

  describe "a security check's finding" do
    setup ctx do
      # Put together from parts, so nobody's scanner takes it for a real key.
      key = "sk_" <> "live_" <> String.duplicate("a1B2", 6)
      workflow = published!(ctx, writes("Use #{key} here.", [%{"check" => "text.secrets"}]))
      run = run!(ctx, workflow)
      [finding] = findings(ctx)

      second =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      %{run: run, finding: finding, second: second, key: key}
    end

    test "never says what it found, and one person can neither mark it nor let it through", ctx do
      assert %{security: true, seen: :new} = ctx.finding
      refute inspect(ctx.finding) =~ ctx.key
      refute inspect(Ash.read!(StepCheck, opts(ctx))) =~ ctx.key

      assert {:error, error} = Scope.update(ctx.finding, :know, %{why: "Fine."}, ctx.admin)
      assert unmarked(Exception.message(error)) =~ "one person can't mark it as known"

      card = card(ctx, ctx.run)

      assert {:error, error} =
               MishkaAutomation.answer_wait(card, %{"answer" => "approved"}, opts(ctx))

      assert unmarked(Exception.message(error)) =~ "one person can't let it through"
      assert reload(ctx, ctx.run).state == :waiting
    end

    test "is known once a second person agrees, never the one who asked", ctx do
      asked = update!(ctx.finding, :ask_known, %{why: "A sample key."}, ctx.admin)
      assert %{seen: :new, asked_why: "A sample key."} = asked

      [card] = asks(ctx)

      assert unmarked(card.decision["prompt"]) =~
               "a security finding, so one person can't mark it as known"

      yes = %{"answer" => "approved"}
      assert {:error, error} = MishkaAutomation.answer_wait(card, yes, opts(ctx))
      assert unmarked(Exception.message(error)) =~ "a second person answers it"
      assert reload(ctx, ctx.run).state == :waiting

      MishkaAutomation.answer_wait!(card, yes, actor: ctx.second, tenant: ctx.site.id)
      drain()
      assert [%{seen: :known, known_by_id: by, known_why: "A sample key."}] = findings(ctx)
      assert by == ctx.second.id
      assert reload(ctx, ctx.run).state == :succeeded
      assert [%{known_by_id: ^by}] = known(ctx)
      assert [line] = said_known(ctx, ctx.run)
      assert line =~ "agreed that \"A key or a token stands here\" is known: A sample key."
    end

    test "stays new when the second person says no", ctx do
      update!(ctx.finding, :ask_known, %{why: "A sample key."}, ctx.admin)
      [card] = asks(ctx)

      MishkaAutomation.answer_wait!(card, %{"answer" => "rejected", "note" => "It is real."},
        actor: ctx.second,
        tenant: ctx.site.id
      )

      assert [%{seen: :new, asked_why: nil}] = findings(ctx)
      assert reload(ctx, ctx.run).state == :waiting
    end

    test "its card says why it asks, and ends with the run and says so", ctx do
      asked = update!(ctx.finding, :ask_known, %{why: "A sample key."}, ctx.admin)
      assert asked.asked_by_id == ctx.admin.id
      [card] = asks(ctx)
      why = unmarked(card.decision["why"])
      assert why =~ ~s(wants this finding marked as known: "A sample key". That takes a second)

      # The run's own card is turned down: the finding is over, and so is its card.
      no = %{"answer" => "rejected", "note" => "Write it without the key."}
      MishkaAutomation.answer_wait!(card(ctx, ctx.run), no, opts(ctx))
      drain()
      ended(ctx, card)
    end

    test "its card ends when the run is cancelled", ctx do
      update!(ctx.finding, :ask_known, %{why: "A sample key."}, ctx.admin)
      [card] = asks(ctx)
      MishkaAutomation.cancel_run!(reload(ctx, ctx.run), opts(ctx))
      drain()
      ended(ctx, card)
    end

    defp ended(ctx, card) do
      assert asks(ctx) == []
      card = Ash.reload!(card, authorize?: false)
      assert card.state == :cancelled
      assert unmarked(Card.gone_text(card)) =~ "The run this finding stood in was stopped"
      finding = Ash.reload!(ctx.finding, authorize?: false)
      assert %{state: :over, over_why: :stopped, asked_why: nil, asked_by_id: nil} = finding
    end

    defp asks(ctx) do
      Wait
      |> Ash.Query.filter(purpose == :extension and state == :open)
      |> Ash.read!(opts(ctx))
    end
  end

  test "a step whose checks pass writes and asks nothing about findings", ctx do
    workflow = published!(ctx, writes(@fine, [%{"check" => "text.alt_text"}]))
    {_run, tables} = queries(fn -> run!(ctx, workflow) end)
    refute "mishka_automation_findings" in tables
    refute "mishka_automation_check_packs" in tables
  end

  test "whoever may not publish the workflow marks nothing", ctx do
    run!(ctx, published!(ctx, writes(@bare, [%{"check" => "text.alt_text"}])))
    [finding] = findings(ctx)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"],
        site_id: ctx.site.id
      )

    assert {:error, %Ash.Error.Forbidden{}} =
             Scope.update(finding, :know, %{why: "Fine."}, reader)
  end

  defp change!(ctx, post, content) do
    post
    |> Ash.Changeset.for_update(:update, %{content: content},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.update!()
  end
end
