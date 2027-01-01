# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksPacksTest do
  @moduledoc """
  "Check packs" and "Findings" on Checks and learning (#337) in a browser's shoes: a site's admin and
  a master who picked the site add a check, make a pack and switch one off, mark a finding as known so
  its run goes on, and a reader sees it all and changes nothing.
  """
  # A page test serves `localhost`, which the node caches.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.StandInRunner, only: [runner!: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{CheckPack, Finding, Scope}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Evals.Page.PackCheckForm
  alias MishkaAutomationWeb.Checks.Words, as: ChecksWords
  alias MishkaAutomationWeb.Control.Map, as: ControlMap
  alias MishkaAutomationWeb.Control.Page
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @bare ~s(<p>Mugs.</p><img src="/mug.webp">)

  setup ctx do
    admin = person(ctx, ["admin:dashboard:automation:*"])
    %{admin: admin, project: create_project!(actor: admin, tenant: ctx.site.id)}
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp page(conn, query \\ %{}) do
    {:ok, view, _html} = live(conn, Routes.checks_path(query))
    settled(view)
  end

  defp press(view, testid) do
    view |> element("[data-testid='#{testid}']") |> render_click()
    settled(view)
  end

  defp yes(view, reason) do
    render_submit(view, "question_confirm", %{"reason" => reason})
    settled(view)
  end

  defp workflow!(ctx, checks, text \\ @bare) do
    draft = %{
      "meta" => %{"name" => "Write the news"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "write", "name" => "Write"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "write",
          "type" => "data.transform",
          "name" => "Write it",
          "settings" => %{"set" => %{"text" => text}},
          "checks" => checks
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  # What the checks `checks` found on one run.
  defp found!(ctx, checks) do
    run!(ctx, workflow!(ctx, checks))
    Ash.read!(Finding, opts(ctx))
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp pack(key), do: "[data-testid=checks-pack][data-key='#{key}']"

  describe "the packs" do
    test "each shows its checks, those on in the profile looked at, and its gates", ctx do
      run!(ctx, workflow!(ctx, [Packs.ref("content", "light")]))
      view = page(as(ctx.admin), profile: "light")

      assert has_element?(view, pack("content") <> " [data-check='text.links'][data-on=true]")
      assert has_element?(view, pack("content") <> " [data-check='text.spelling'][data-on=false]")
      assert has_element?(view, pack("content") <> " [data-gate=fail]")

      assert has_element?(
               view,
               pack("content") <> " [data-testid=checks-pack-rate]",
               words("1 failed")
             )

      assert has_element?(view, pack("cms") <> " [data-testid=checks-pack-rate]", "no result yet")

      view |> element("[data-testid=checks-packs-profile-standard]") |> render_click()
      assert has_element?(view, pack("content") <> " [data-check='text.spelling'][data-on=true]")
    end

    test "a pack opens its checks and its workflows, a check what it found, and Back each of them",
         ctx do
      finding =
        ctx |> found!([Packs.ref("content", "light")]) |> Enum.find(&(&1.pack == "content"))

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn)
        row = pack("content") <> " [data-testid=checks-pack-check]"
        assert has_element?(view, row <> " [data-testid=checks-pack-found]", words("1 new"))

        view |> element(pack("content") <> " [data-testid=checks-pack-open]") |> render_click()
        in_pack = Routes.checks_path(pack: "content")
        assert_patch(view, in_pack)
        settled(view)

        assert has_element?(view, "[data-testid=checks-pack-user]", "Write the news")
        assert has_element?(view, "[data-testid=checks-pack-user]", words("Write it (Light)"))
        assert has_element?(view, "[data-testid=checks-pack-findings]", "See its")

        view
        |> element("[data-testid=checks-pack-drawer-check]", finding.check_name)
        |> render_click()

        in_check = assert_patch(view)
        assert in_check =~ "check="
        settled(view)
        assert has_element?(view, "[data-testid=checks-check-finding]", finding.said)

        # The address of a check, and Back to its pack.
        {:ok, again, _html} = live(conn, in_check)
        assert again |> settled() |> has_element?("[data-testid=checks-check-drawer]")
        view = render_patch(view, in_pack) && settled(view)
        assert has_element?(view, "[data-testid=checks-pack-drawer]")
        refute has_element?(view, "[data-testid=checks-check-drawer]")

        view = again
        press(view, "checks-check-findings")

        # The browser keeps the part after the # for itself.
        assert_patch(
          view,
          Routes.checks_path(tab: "findings", findings: "all", check: "content/" <> finding.check)
        )

        assert has_element?(view, "[data-testid=checks-findings-check]", finding.check_name)

        assert view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-testid=finding-check]")
               |> Enum.all?(&(LazyHTML.text(&1) =~ finding.check_name))
      end
    end

    test "a pack or a check that is gone is said so, and closing leaves the address", ctx do
      for query <- [[pack: "made.gone"], [pack: "content", check: "gone"]] do
        view = page(as(ctx.admin), query)
        assert has_element?(view, "[data-testid=checks-pack-gone]")
        render_click(view, "close_window", %{"id" => "checks-packs-drawer"})
        assert_patch(view, Routes.checks_path())
      end
    end

    test "an Undo pressed on another tab brings the pack back where it is seen", ctx do
      view = page(as(ctx.admin), pack: "cms")
      view |> press("checks-pack-off") |> yes("The policy page moves this week")
      assert has_element?(view, pack("cms") <> "[data-off=true]")

      press(view, "checks-tabs-lessons")
      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      settled(view)
      assert has_element?(view, pack("cms") <> "[data-off=false]")
    end

    test "the packs of code say where they run, and that a site without a server runner needs one",
         ctx do
      line = &(pack(&1) <> " [data-testid=checks-pack-place]")
      drawer = "[data-testid=checks-pack-drawer-place]"

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, profile: "standard")

        for {key, check} <- [{"elixir", "sobelow"}, {"js", "js.lint"}] do
          assert has_element?(view, pack(key) <> " [data-check='#{check}'][data-on=true]")
          assert has_element?(view, line.(key), "Needs a place to run code")
          assert has_element?(view, line.(key) <> " a[href='#{Routes.agents_path()}']")
        end

        refute has_element?(view, line.("content"))
        view |> element(pack("js") <> " [data-testid=checks-pack-open]") |> render_click()
        assert has_element?(view, drawer <> " a[href='#{Routes.agents_path()}']", "Pair one")
      end

      runner!(ctx)
      view = page(as(ctx.admin), profile: "standard")
      assert has_element?(view, line.("js"), "on the server runner")
      view |> element(pack("js") <> " [data-testid=checks-pack-open]") |> render_click()
      assert has_element?(view, drawer, "on the server runner")
    end

    test "the drawer of a pack and of a check says how much is on, and on which profile", ctx do
      view = page(as(ctx.admin), profile: "light")
      shown = fn -> view |> render() |> unmarked() end

      view |> element(pack("content") <> " [data-testid=checks-pack-open]") |> render_click()
      assert shown.() =~ ~r/\d+ of \d+ checks on/
      assert shown.() =~ "Profile: Light"

      view
      |> element("[data-testid=checks-pack-drawer-check]", "spelling")
      |> render_click()

      assert shown.() =~ "Off in Light"
      view |> element("[data-testid=checks-packs-profile-standard]") |> render_click()
      assert shown.() =~ "On in Standard"
    end

    test "an admin and a master switch one off with a reason, and on again", ctx do
      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn)
        view |> element(pack("cms") <> " [data-testid=checks-pack-open]") |> render_click()
        view |> press("checks-pack-off") |> yes("The policy page moves this week")

        assert has_element?(view, pack("cms") <> "[data-off=true]")
        assert has_element?(view, "[data-testid=checks-pack-off-why]", "The policy page moves")
        press(view, "checks-pack-on")
        assert has_element?(view, pack("cms") <> "[data-off=false]")
      end
    end

    test "a pack that holds a security check is off once a second person agrees", ctx do
      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, pack: "content")
        press(view, "checks-pack-off")
        assert view |> render() |> unmarked() =~ "a second one is asked in Decisions"
        yes(view, "We move to another one")

        assert has_element?(view, pack("content") <> "[data-off=false]")
        assert has_element?(view, "[data-testid=checks-pack-asked]", "We move to another one")
        refute has_element?(view, "[data-testid=checks-pack-off]")

        press(view, "checks-pack-back")
        refute has_element?(view, "[data-testid=checks-pack-asked]")
        assert has_element?(view, "[data-testid=checks-pack-off]")
      end
    end

    test "a security check a person added leaves its pack once a second person agrees", ctx do
      {:ok, pack} = Scope.create(CheckPack, :make, %{name: "Ours"}, ctx.admin, ctx.site.id)
      added = %{check: %{check: "text.secrets", name: "Keys", from: "light"}}
      {:ok, %{checks: [%{"id" => id}]}} = Scope.update(pack, :add_check, added, ctx.admin)
      view = page(as(ctx.admin), pack: pack.key, check: id)

      view |> press("checks-check-remove") |> yes("It is asked twice")
      assert view |> render() |> unmarked() =~ "take it out of the pack"
      refute has_element?(view, "[data-testid=checks-check-remove]")
      assert [%{checks: [_still]}] = Ash.read!(CheckPack, opts(ctx))

      press(view, "checks-check-set-back")
      assert has_element?(view, "[data-testid=checks-check-remove]")
    end

    test "a pack is made with the head button, and its check with the other", ctx do
      view = page(as(ctx.admin))
      press(view, "checks-head-automation.checks.new_pack")

      new = form(view, "#checks-packs-form-1-form", %{"form" => %{"name" => "House rules"}})
      render_submit(new)
      settled(view)
      assert Ash.read!(CheckPack, opts(ctx)) == []

      render_submit(new, %{"form" => %{"first" => ["text.links"]}})
      settled(view)
      assert %{key: key} = Ash.read_one!(CheckPack, opts(ctx))
      assert has_element?(view, pack(key), "House rules")
      assert has_element?(view, pack(key) <> " [data-check='text.links']")

      press(view, "checks-head-automation.checks.new_check")
      form = "#checks-packs-form-2-form"

      view
      |> element("[id^='search-select-checks-packs-form-2'][id$='check']")
      |> render_hook("relation_select", %{
        "filter" => "check",
        "id" => "letters_most",
        "label" => "has at most this many letters"
      })

      # The box says the check in words, and the value it needs is asked for at its own box.
      assert has_element?(view, form <> " [value='has at most this many letters']")
      refute has_element?(view, form <> " input[type=text][value=letters_most]")
      typed = %{"pack" => key, "name" => "Title length"}

      view |> form(form, %{"form" => Map.put(typed, "value", "short")}) |> render_submit()
      settled(view)
      assert render(view) =~ "It needs a number, such as 60."

      view
      |> form(form, %{"form" => Map.merge(typed, %{"path" => "output.title", "value" => "60"})})
      |> render_submit()

      settled(view)
      assert has_element?(view, pack(key) <> " [data-testid=checks-pack-check]", "Title length")
    end

    # The form's keys, all of them, and what `check` is picked from: nothing typed is run.
    test "New check picks an installed check, and nothing typed there runs as a command", ctx do
      assert %{accept: accept} = Ash.Resource.Info.action(PackCheckForm, :save)

      assert Enum.sort(accept) ==
               [
                 :check,
                 :from,
                 :kind,
                 :name,
                 :options,
                 :pack,
                 :path,
                 :timeout,
                 :value,
                 :when_fails
               ]

      {:ok, row} = Packs.row("content", ctx.admin)

      add =
        &Scope.update(row, :add_check, %{check: %{"check" => &1, "options" => %{}}}, ctx.admin)

      assert {:error, %Ash.Error.Invalid{}} = add.("make test")
      assert {:ok, %CheckPack{checks: [%{"check" => "text.links"}]}} = add.("text.links")

      picked = %{kind: :judge, check: "judge.written", when_fails: "hold"}
      assert %{"when_fails" => "ask"} = PackCheckForm.Save.check(&picked[&1])

      view = page(as(ctx.admin))
      press(view, "checks-head-automation.checks.new_check")
      form = "#checks-packs-form-1-form"
      view |> form(form, form: %{kind: "judge"}) |> render_change()
      assert has_element?(view, form <> " option[value='judge.written'], " <> form, "judge")
      refute has_element?(view, form <> " [name='form[path]']")
      refute has_element?(view, form <> " select[name='form[when_fails]'] option[value=hold]")
      assert has_element?(view, form <> " select[name='form[when_fails]'] option[value=ask]")

      typed = %{"form" => %{"kind" => "judge", "check" => "judge.written"}}
      view |> element(form) |> render_change(typed)
      assert has_element?(view, form, "The rule says what a good answer does")
    end

    test "a judge's rule that is empty or repeats its problem is refused, and its drawer says it only warns",
         ctx do
      {:ok, row} = Packs.row("content", ctx.admin)

      save = fn options ->
        PackCheckForm
        |> Ash.Changeset.for_create(
          :save,
          %{
            pack: "content",
            name: "No price",
            kind: :judge,
            check: "judge.written",
            options: options,
            when_fails: "ask"
          },
          actor: ctx.admin
        )
        |> Ash.create()
      end

      for {options, says} <- [
            {%{}, "Write the rule."},
            {%{"rule" => "It names a price.", "problem" => "it names a price"},
             "This says what was wrong."}
          ] do
        assert {:error, %{errors: [%{field: :options, message: message}]}} = save.(options)
        assert message =~ says
      end

      check = %{
        "check" => "judge.written",
        "name" => "No price",
        "options" => %{"rule" => "It names no price"},
        "when_fails" => "ask"
      }

      {:ok, _pack} = Scope.update(row, :add_check, %{check: check}, ctx.admin)
      assert ChecksWords.when_fails(:judge, "ask") =~ "It only warns."
      assert ChecksWords.when_fails(:rule, "ask") == "A person is asked"
    end

    test "on All sites no pack is there, and its head buttons open nothing", ctx do
      AdminSite.keep(ctx.master, AdminSite.all())
      view = page(ctx.master_conn)
      refute has_element?(view, "[data-testid=checks-packs]")

      for key <- ["new_pack", "new_check"],
          do:
            assert(
              has_element?(view, "[data-testid='checks-head-automation.checks.#{key}'][disabled]")
            )

      render_click(view, "head", %{"key" => "automation.checks.new_pack"})
      refute view |> settled() |> has_element?("[data-testid=checks-new-pack-save]")
    end

    test "who only reads the page changes no pack", ctx do
      reader = person(ctx, ["admin:dashboard:automation:checks"])
      view = reader |> as() |> page()
      view |> element(pack("content") <> " [data-testid=checks-pack-open]") |> render_click()
      assert has_element?(view, "[data-testid=checks-pack-drawer]")
      refute has_element?(view, "[data-testid=checks-pack-off]")
      refute has_element?(view, "[data-testid=checks-pack-add]")

      view = page(as(reader), new: "pack")
      refute has_element?(view, "[data-testid=checks-new-pack-save]")

      view = page(as(reader), pack: "content", check: "text.links")
      assert has_element?(view, "[data-testid=checks-check-found]", "may not open workflows")
      refute has_element?(view, "[data-testid=checks-check-findings]")
      view = page(as(reader), tab: "findings")
      assert has_element?(view, "[data-testid=checks-findings-closed]")
    end
  end

  test "the loop counts the week's step runs a check looked at", ctx do
    view = page(as(ctx.admin))
    assert has_element?(view, "[data-testid=checks-loop-steps]", "each one is recorded")

    run!(ctx, workflow!(ctx, [%{"check" => "text.alt_text"}, %{"check" => "text.links"}]))
    view = page(as(ctx.admin))
    assert has_element?(view, "[data-testid=checks-loop-steps]", words("1 was checked"))
  end

  test "the Control room's Checks box says what stands, and only to who may read workflows",
       ctx do
    workflow = workflow!(ctx, [%{"check" => "text.alt_text"}])
    run!(ctx, workflow)
    boxes = &Map.new(ControlMap.graph(Page.read(&1)).nodes, fn box -> {box.id, box} end)

    for user <- [ctx.admin, %{ctx.master | site_id: ctx.site.id}, %{ctx.master | site_id: nil}] do
      assert %{n: "1", state: :fail, later: false} = boxes.(user)["checks"]
      assert %{n: "—", later: false} = boxes.(user)["evals"]
    end

    reader = person(ctx, ["admin:dashboard:automation:run"])
    assert %{n: "—", rows: []} = boxes.(reader)["checks"]

    {:ok, _known} =
      Finding
      |> Ash.read_one!(opts(ctx))
      |> Scope.update(:know, %{why: "It is decoration."}, ctx.admin)

    assert %{n: "0", state: :ok, rows: [_new, {_known_label, "1"} | _runs]} =
             boxes.(ctx.admin)["checks"]
  end

  describe "the findings" do
    test "a new one keeps its run; marked as known by an admin or a master, the run goes on",
         ctx do
      workflow = workflow!(ctx, [%{"check" => "text.alt_text"}])

      for conn <- [as(ctx.admin), ctx.master_conn] do
        run = run!(ctx, workflow)
        assert run.state == :waiting

        view = page(conn, tab: "findings")
        assert has_element?(view, "[data-testid=checks-findings-gate][data-state=closed]")
        row = "[data-testid=check-finding][data-seen=new]"
        assert has_element?(view, row, "Image has no alt text")

        view |> element(row) |> render_click()
        view |> settled() |> press("checks-finding-know") |> yes("It is decoration.")

        assert has_element?(view, "[data-testid=checks-findings-gate][data-state=open]")
        drain()
        assert reload(ctx, run).state == :succeeded

        view = page(conn, tab: "findings", findings: "known")
        assert has_element?(view, "[data-testid=check-finding][data-seen=known]")
        view |> element("[data-testid=check-finding]:first-of-type") |> render_click()
        settled(view)
        assert has_element?(view, "[data-testid=checks-finding-why]", "It is decoration.")
        refute has_element?(view, "[data-testid=checks-finding-block]")
      end
    end

    test "the address keeps one workflow's and names the open one, for the site and a master",
         ctx do
      workflow = workflow!(ctx, [Packs.ref("content", "light")])
      run!(ctx, workflow)
      run!(ctx, workflow!(ctx, [Packs.ref("content", "light")], "<p>One.</p><img src='/a.webp'>"))
      only = [tab: "findings", findings: "all", workflow: workflow.id]
      drawer = "[data-testid=checks-finding-drawer]"

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, tab: "findings", findings: "all")
        all = count(view)
        view = page(conn, only)
        assert has_element?(view, "[data-testid=checks-findings-workflow]", "Write the news")
        assert count(view) < all

        assert view |> element("[data-testid=checks-findings-view-new]") |> render() =~
                 ~r/>\s*#{count(view)}\s*</

        refute has_element?(view, drawer)

        view |> element("[data-testid=checks-findings-workflow]") |> render_click()
        settled(view)

        assert view |> element("[data-testid=checks-findings-view-new]") |> render() =~
                 ~r/>\s*#{all}\s*</

        view = page(conn, only)

        view |> element("[data-testid=check-finding]:first-of-type") |> render_click()
        to = view |> settled() |> assert_patch()
        assert to =~ "finding="

        {:ok, again, _html} = live(conn, to)
        assert again |> settled() |> has_element?(drawer)

        render_click(again, "close_window", %{"id" => "checks-findings-drawer"})
        refute assert_patch(again) =~ "finding="
      end
    end

    defp count(view),
      do:
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=check-finding]")
        |> Enum.count()

    test "New, Known and one check are in the address; a new finding shows by itself", ctx do
      workflow = workflow!(ctx, [%{"check" => "text.alt_text"}])

      view =
        page(as(ctx.admin), tab: "findings", findings: "new", check: "step/text.alt_text")

      # Nothing says its name yet.
      assert has_element?(view, "[data-testid=checks-findings-check]", "one check")
      assert has_element?(view, "[data-testid=checks-findings-none]")

      # Held while it happens, so that letting it go is one move of everything, read at once.
      render_click(view, "live_hold", %{})
      run!(ctx, workflow)
      ref = watch_telemetry([LivePage.settled_event()])
      render_click(view, "live_release", %{})
      assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, _page}
      settled(view)
      assert has_element?(view, "[data-testid=check-finding]")

      view |> element("[data-testid=checks-findings-view-known]") |> render_click()
      settled(view)
      refute has_element?(view, "[data-testid=check-finding]")

      assert has_element?(
               view,
               "[data-testid=check-findings-empty]",
               "No known finding of"
             )
    end

    test "a repaired one is under Fixed, its drawer says so, and nothing may be done to it",
         ctx do
      [finding] = found!(ctx, [%{"check" => "text.alt_text"}])

      {:ok, _over} =
        finding
        |> Ash.Changeset.for_update(:over, %{over_why: :fixed},
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.update()

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, tab: "findings")
        assert has_element?(view, "[data-testid=check-findings-empty]", "Nothing new")
        press(view, "checks-findings-view-fixed")
        assert has_element?(view, "[data-testid=finding-seen]", "Fixed")

        view |> element("[data-testid=check-finding]") |> render_click()
        settled(view)
        assert has_element?(view, "[data-testid=checks-finding-note]", "It was repaired")
        refute has_element?(view, "[data-testid=checks-finding-know]")
        refute has_element?(view, "[data-testid=checks-finding-block]")
      end
    end

    test "a view keeps the chips, a chip's × keeps the view, and the empty list offers both",
         ctx do
      [%{workflow_id: id} | _more] = found!(ctx, [Packs.ref("content", "light")])
      kept = [tab: "findings", findings: "fixed", pack: "content", workflow: id]

      for conn <- [as(ctx.admin), ctx.master_conn] do
        view = page(conn, kept)
        assert has_element?(view, "[data-testid=checks-findings-pack]", "Content")
        assert has_element?(view, "[data-testid=check-findings-empty]", "what is picked above")
        refute has_element?(view, "[data-testid=checks-findings-gate]")

        press(view, "checks-findings-view-new")
        assert_patch(view, Routes.checks_path(Keyword.put(kept, :findings, "new")))

        press(view, "checks-findings-workflow")
        assert_patch(view, Routes.checks_path(tab: "findings", findings: "new", pack: "content"))
        assert has_element?(view, "[data-testid=check-finding]")

        view = page(conn, kept)
        press(view, "check-findings-all")
        assert_patch(view, Routes.checks_path(Keyword.put(kept, :findings, "all")))
        assert has_element?(view, "[data-testid=check-finding]")

        view = page(conn, kept)
        press(view, "check-findings-every")
        assert_patch(view, Routes.checks_path(tab: "findings", findings: "fixed"))
      end
    end

    test "before any step was checked it says where checks are picked", ctx do
      view = page(as(ctx.admin), tab: "findings")

      assert has_element?(
               view,
               "[data-testid=checks-findings-unchecked]",
               "Pick a pack on a step"
             )
    end

    test "its drawer leads to its check, its pack, its workflow and its run", ctx do
      finding =
        ctx |> found!([Packs.ref("content", "light")]) |> Enum.find(&(&1.pack == "content"))

      view = page(as(ctx.admin), tab: "findings", finding: finding.id)
      to = &"[data-testid=checks-finding-to-#{&1}]"

      assert has_element?(
               view,
               to.("workflow") <> "[href='#{Routes.workflow_path(finding.workflow_id)}']"
             )

      assert has_element?(view, to.("run"), "#")
      assert has_element?(view, to.("step"))
      view |> element(to.("check")) |> render_click()
      settled(view)
      assert has_element?(view, "[data-testid=checks-check-drawer]")
      assert has_element?(view, "[data-testid=checks-check-finding]", finding.said)

      # A master on All sites has no pack to open, so these two are words there.
      AdminSite.keep(ctx.master, AdminSite.all())
      view = page(ctx.master_conn, tab: "findings", finding: finding.id)
      assert has_element?(view, "[data-testid=checks-finding-drawer]", finding.check_name)
      refute has_element?(view, to.("check"))
      refute has_element?(view, to.("pack"))
    end

    test "one of a security check asks a second person, who finds it in Decisions", ctx do
      # Put together from parts, so nobody's scanner takes it for a real key.
      key = "sk_" <> "live_" <> String.duplicate("a1B2", 6)
      run!(ctx, workflow!(ctx, [%{"check" => "text.secrets"}], "Use #{key}."))

      view = page(as(ctx.admin), tab: "findings")
      refute render(view) =~ key
      view |> element("[data-testid=check-finding]") |> render_click()
      settled(view)
      refute has_element?(view, "[data-testid=checks-finding-know]")
      view |> press("checks-finding-ask") |> yes("It is the sample key of our docs")

      assert %{asked_why: "It is the sample key of our docs", seen: :new} =
               Ash.read_one!(Finding, opts(ctx))

      assert has_element?(view, "[data-testid=checks-finding-note]", "asked a second person")
      refute has_element?(view, "[data-testid=checks-finding-ask]")
    end

    test "a master on All sites sees every site's, each with its site", ctx do
      run!(ctx, workflow!(ctx, [%{"check" => "text.alt_text"}]))
      AdminSite.keep(ctx.master, AdminSite.all())
      view = page(ctx.master_conn, tab: "findings")
      assert has_element?(view, "[data-testid=finding-site]", ctx.site.name)
      view |> element("[data-testid=check-finding]") |> render_click()
      assert view |> settled() |> has_element?("[data-testid=checks-finding-drawer]")
    end
  end
end
