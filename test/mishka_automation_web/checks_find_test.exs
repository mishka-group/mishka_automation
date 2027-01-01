# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksFindTest do
  @moduledoc """
  What the lists of Checks and learning (#420) are searched by and kept to: the words in the address,
  the pickers of a check, a workflow and a pack, one run's findings, and the packs a page at a time.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  alias MishkaAutomation.{CheckPack, Finding, Scope}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Evals.Page.ChecksSearch
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @alt "Every image has alt text"
  @findings %{"tab" => "findings", "findings" => "all"}

  setup ctx do
    admin = person(ctx, ["admin:dashboard:automation:*"])
    %{admin: admin, project: create_project!(actor: admin, tenant: ctx.site.id)}
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp page(conn, query) do
    {:ok, view, _html} = live(conn, Routes.checks_path(query))
    settled(view)
  end

  defp press(view, testid) do
    view |> element("[data-testid='#{testid}']") |> render_click()
    settled(view)
  end

  # Types `words` into the box `of`; the page's own message puts them into its address.
  defp find(view, of, words) do
    view
    |> element("[data-testid=checks-find-#{of}] form")
    |> render_change(%{"form" => %{"#{of}" => words}})

    settled(view)
  end

  # What the picker of `key` offers once its box is pressed.
  defp listed(view, key) do
    press(view, "checks-pick-" <> key)

    view
    |> element("[data-testid=checks-picker] [id^=search-select-][id$=-pick]")
    |> render_hook("relation_focus", %{"filter" => "pick"})

    view |> settled() |> element("[data-testid=checks-picker]") |> render() |> unmarked()
  end

  defp pick(view, key, value) do
    press(view, "checks-pick-" <> key)

    view
    |> element("[data-testid=checks-picker] form")
    |> render_change(%{"form" => %{"pick" => value}})

    settled(view)
  end

  # A live run of a workflow `name` whose picture has no alt text, and what was found in it.
  defp found!(ctx, name, given \\ []) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "data.transform",
          "name" => "Write #{name}",
          "settings" => %{"set" => %{"text" => ~s(<img src="/#{name}.webp">)}},
          "checks" => given[:checks] || [Packs.ref("content", "light")]
        }
      ]
    }

    id = (given[:project] || ctx.project).id
    workflow = published_workflow!(%{project_id: id, draft: draft}, opts(ctx))
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    %{workflow: workflow, run: run}
  end

  defp rows(view),
    do:
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=check-finding]")
      |> Enum.map(&LazyHTML.text/1)

  test "the loop says how many steps passed at the first try, and leads to what still fails",
       ctx do
    view = ctx.admin |> as() |> page([])
    refute has_element?(view, "[data-testid=checks-loop-since]")

    found!(ctx, "Tulips")
    view = ctx.admin |> as() |> page([])
    better = view |> element("[data-testid=checks-loop-better]") |> render() |> unmarked()
    assert better =~ "0 of 1 checked steps passed at the first try."
    assert better =~ "this is a count, not a proof"

    assert view |> element("[data-testid=checks-loop-steps] [data-role=before]") |> render() =~
             "last week"

    assert has_element?(view, "[data-testid=checks-spend-failed]", "failed first")
    refute has_element?(view, "[data-testid=checks-spend-repaired] a")
    assert has_element?(view, "[data-testid=checks-spend-of]", "No judge was asked.")

    press(view, "checks-loop-still")
    assert assert_patch(view) =~ "tab=findings"
    assert has_element?(view, "[data-testid=check-finding]")
  end

  describe "the findings" do
    test "are searched by what was said, the step and the check; the words are in the address",
         ctx do
      found!(ctx, "Tulips")
      found!(ctx, "Mugs")
      all = ctx.admin |> as() |> page(@findings) |> rows() |> length()

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, @findings)
        find(view, :findings, "write tulips")
        assert assert_patch(view) =~ "q=write"
        assert [_one | _more] = kept = rows(view)
        assert length(kept) < all
        refute Enum.any?(kept, &(&1 =~ "Mugs"))

        assert view |> element("[data-testid=checks-findings-view-all]") |> render() =~
                 ~r/>\s*#{length(kept)}\s*</

        # A sign of the database is a letter like any other.
        find(view, :findings, "100%_")
        assert rows(view) == []
        assert has_element?(view, "[data-testid=check-findings-empty]", "Nothing found for")
        press(view, "check-findings-every")
        assert length(rows(view)) == all
      end
    end

    test "the box keeps what is typed, and follows the address when a link changes it", ctx do
      found!(ctx, "Tulips")
      view = page(as(ctx.admin), Map.put(@findings, "q", "tulips"))
      assert has_element?(view, "[data-testid=checks-find-findings] input[value='tulips']")

      find(view, :findings, "tulip")
      assert has_element?(view, "[data-testid=checks-find-findings] input[value='tulip']")

      # The browser's Back.
      render_patch(view, Routes.checks_path(@findings))
      settled(view)
      refute has_element?(view, "[data-testid=checks-find-findings] input[value='tulip']")
    end

    test "are kept to a check, a workflow and a pack that something was found of", ctx do
      %{workflow: %{id: id}} = found!(ctx, "Tulips")
      found!(ctx, "Mugs")
      view = page(as(ctx.admin), @findings)

      assert listed(view, "workflow") =~ "Mugs"
      press(view, "checks-pick-workflow")
      refute has_element?(view, "[data-testid=checks-picker]")

      pick(view, "workflow", id)
      assert has_element?(view, "[data-testid=checks-findings-workflow]", "Tulips")
      refute has_element?(view, "[data-testid=checks-pick-workflow]")
      refute has_element?(view, "[data-testid=checks-picker]")
      refute Enum.any?(rows(view), &(&1 =~ "Mugs"))

      pick(view, "check", "content/text.alt_text")
      assert has_element?(view, "[data-testid=checks-findings-check]", @alt)
      assert Enum.all?(rows(view), &(&1 =~ @alt))

      assert listed(view, "pack") =~ "Content"

      view
      |> element("[data-testid=checks-picker] form")
      |> render_change(%{"form" => %{"pick" => "content"}})

      settled(view)
      assert [_one] = rows(view)
      assert has_element?(view, "[data-testid=checks-findings-pack]", "Content")
    end

    test "offers a member of a project what is theirs, and a master on All sites every site's",
         ctx do
      found!(ctx, "Tulips")
      theirs = create_project!(actor: ctx.admin, tenant: ctx.site.id)
      found!(ctx, "Mugs", project: theirs)
      member = person(ctx, ["admin:dashboard:automation:workflow"])

      MishkaAutomation.add_member!(
        %{project_id: theirs.id, user_id: member.id, role: :viewer},
        opts(ctx)
      )

      view = page(as(member), @findings)
      offered = listed(view, "workflow")
      assert offered =~ "Mugs"
      refute offered =~ "Tulips"

      AdminSite.keep(ctx.master, AdminSite.all())
      view = page(ctx.master_conn, @findings)
      assert listed(view, "workflow") =~ "Tulips"
    end

    test "one of a check that two packs ask counts for it in both, and each leads to it", ctx do
      {:ok, pack} = Scope.create(CheckPack, :make, %{name: "House rules"}, ctx.admin, ctx.site.id)
      alt = %{check: "text.alt_text", from: "light"}
      {:ok, %{checks: [%{"id" => id}]}} = Scope.update(pack, :add_check, %{check: alt}, ctx.admin)
      refs = [Packs.ref("content", "light"), Packs.ref(pack.key, "light")]
      found!(ctx, "Tulips", checks: refs)

      for conn <- [as(ctx.admin), ctx.master_conn],
          {key, id} <- [{"content", "text.alt_text"}, {pack.key, id}] do
        view = page(conn, %{"pack" => key, "check" => id})
        assert text(view, "checks-check-found") =~ "1 of 1"
        assert has_element?(view, "[data-testid=checks-check-month]", "1")
        press(view, "checks-check-findings")
        assert [row] = rows(view)
        assert row =~ @alt
        refute row =~ "(in"
        assert has_element?(view, "[data-testid=checks-findings-check]", @alt)
      end

      # From the finding back to its check.
      view = page(as(ctx.admin), Map.put(@findings, "pack", pack.key))
      view |> element("[data-testid=check-finding]") |> render_click()
      settled(view)
      press(view, "checks-finding-to-check")
      assert has_element?(view, "[data-testid=checks-check-drawer]")

      # Two checks of one name say their packs.
      view = page(as(ctx.admin), @findings)
      found!(ctx, "Mugs", checks: [Packs.ref(pack.key, "light")])
      picker = listed(view, "check")
      assert picker =~ @alt <> " · Content"
      assert picker =~ @alt <> " · House rules"
    end

    test "of what is not there, or never found anything, no view is offered", ctx do
      found!(ctx, "Tulips")

      for {query, says} <- [
            {%{"check" => "nope"}, "There is no such thing here"},
            {%{"check" => "content/nope"}, "There is no such thing here"},
            {%{"pack" => "made.nope"}, "There is no such thing here"},
            {%{"check" => "content/text.links"}, "It has found nothing yet"}
          ] do
        view = page(as(ctx.admin), Map.put(query, "tab", "findings"))
        assert has_element?(view, "[data-testid=checks-findings-none]", says)
        refute has_element?(view, "[data-testid=check-findings-all]")
        press(view, "checks-findings-every")
        refute rows(view) == []
      end
    end

    test "New, Known, Fixed and Ended make up All, and what a stopped run left is under Ended",
         ctx do
      %{run: run} = found!(ctx, "Tulips")
      found!(ctx, "Mugs")
      MishkaAutomation.cancel_run!(MishkaAutomation.get_run!(run.id, opts(ctx)), opts(ctx))
      drain()

      view = page(as(ctx.admin), @findings)
      counts = Map.new(~w(new known fixed ended all), &{&1, count(view, &1)})
      assert %{"ended" => ended, "new" => new, "all" => all} = counts
      assert ended > 0 and new > 0
      assert counts |> Map.delete("all") |> Map.values() |> Enum.sum() == all

      press(view, "checks-findings-view-ended")
      assert length(rows(view)) == ended
      assert Enum.all?(rows(view), &(&1 =~ "Tulips"))
    end

    defp count(view, name) do
      [count] =
        Regex.run(~r/(\d+)\s*$/, text(view, "checks-findings-view-" <> name),
          capture: :all_but_first
        )

      String.to_integer(count)
    end

    defp text(view, testid),
      do:
        view
        |> element("[data-testid=#{testid}]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> unmarked()

    test "a finding's drawer leads to all of its run", ctx do
      %{run: run} = found!(ctx, "Tulips")
      found!(ctx, "Mugs")
      %{number: number} = MishkaAutomation.get_run!(run.id, opts(ctx))
      finding = Finding |> Ash.read!(opts(ctx)) |> Enum.find(&(&1.last_run_id == run.id))

      view = page(as(ctx.admin), Map.put(@findings, "finding", finding.id))
      press(view, "checks-finding-to-of-run")
      assert has_element?(view, "[data-testid=checks-findings-run]", "##{number}")
      refute Enum.any?(rows(view), &(&1 =~ "Mugs"))
      press(view, "checks-findings-run")
      assert Enum.any?(rows(view), &(&1 =~ "Mugs"))

      # An id that is no run's keeps nothing, and no other word is read as one.
      view = page(as(ctx.admin), Map.put(@findings, "run", Ash.UUIDv7.generate()))
      assert rows(view) == []
      view = page(as(ctx.admin), Map.put(@findings, "run", "4801"))
      refute rows(view) == []
    end
  end

  describe "the packs" do
    test "few are not searched; many are nine at a time and found by their own or a check's name",
         ctx do
      view = page(as(ctx.admin), %{})
      refute has_element?(view, "[data-testid=checks-find-packs]")
      refute has_element?(view, "[data-testid=checks-packs-more]")

      for n <- 1..9 do
        assert {:ok, _pack} =
                 Scope.create(CheckPack, :make, %{name: "House #{n}"}, ctx.admin, ctx.site.id)
      end

      view = page(as(ctx.admin), %{})
      assert cards(view) == 9
      press(view, "checks-packs-more")
      assert cards(view) > 9

      find(view, :packs, "house 7")
      assert assert_patch(view) =~ "q=house"
      assert cards(view) == 1

      find(view, :packs, "ALT text")
      assert has_element?(view, "[data-testid=checks-pack][data-key=content]")

      find(view, :packs, "nothing like it")
      assert has_element?(view, "[data-testid=checks-packs-none]", "nothing like it")
      view |> element("[data-testid=checks-packs-none] a") |> render_click()
      assert cards(settled(view)) == 9
    end

    defp cards(view),
      do:
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=checks-pack]")
        |> Enum.count()
  end

  test "a box sends only its own words, cut, and nothing for what is no text" do
    ChecksSearch.typed(%{"form" => %{"packs" => String.duplicate("a", 200)}}, %{})
    assert_received {:checks_find, words}
    assert String.length(words) == 80
    ChecksSearch.typed(%{"form" => %{"packs" => ["a"]}}, %{})
    ChecksSearch.typed(%{}, %{})
    refute_received {:checks_find, _words}
  end
end
