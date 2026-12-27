# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.EvalsPageTest.NoBuilder do
  @moduledoc "A site whose builder assistant has no suite: its subject is taken out."
  use MishkaInstaller.Event.Hook, event: "automation:eval:subjects", initial: %{priority: 90}

  @impl true
  def call(data),
    do: {:reply, %{data | modules: data.modules -- [MishkaAutomation.AI.Evals.Builder]}}
end

defmodule MishkaAutomationWeb.EvalsPageTest do
  @moduledoc """
  The Evals page (#329) in a browser's shoes: who sees which suites and numbers, what a site with
  no example reads, the tiles and their drawers, each view, New suite, a suite run from its row, the
  run of every suite with its stop, the night's settings, the switch that hides it, and an
  extension's subject that brings its row with no line of the page.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalFullRun, EvalSuite, Scope}
  alias MishkaAutomation.Evals.Night
  alias MishkaAutomation.Test.ProbeEvals
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @evals "admin:dashboard:automation:evals"
  @writes [@evals <> ":write"]

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
    without_shipped!()
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp admin(ctx), do: person(ctx, ["admin:dashboard:automation:*"])

  defp open(user_or_conn, path \\ Routes.evals_path())
  defp open(%Plug.Conn{} = conn, path), do: conn |> live(path) |> opened()
  defp open(user, path), do: user |> as() |> live(path) |> opened()

  defp opened({:ok, view, _html}), do: settled(view)
  defp opened(other), do: other

  # Each read may start the next: the numbers, which make the suites, then what the page heard of
  # that, then the table.
  defp settled(view) do
    for _read <- 1..4, do: render_async(view)
    view
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp text(view, selector), do: view |> texts(selector) |> Enum.join(" ")
  defp tile(view, key), do: text(view, "[data-testid=evals-tile-#{key}]")
  defp names(view), do: texts(view, "[data-testid=evals-row] [data-role=name]")
  defp row(suite), do: "[data-testid=evals-row][data-suite='#{suite.id}']"
  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp played!(suite, goods) do
    for {good, n} <- Enum.with_index(goods),
        do: example!(suite, "example #{n}", input: %{"good" => good}, expect: ["probe.says"])

    run!(suite)
  end

  defp rename!(from, to) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    Ecto.Adapters.SQL.query!(repo, "ALTER TABLE #{from} RENAME TO #{to}")
  end

  test "a next page that could not be read keeps the rows drawn and is asked again", ctx do
    admin = admin(ctx)

    for n <- 1..24 do
      params = %{name: "Suite #{n}", proves: "It works.", subject: "probe.search"}
      {:ok, _made} = Scope.create(EvalSuite, :make, params, admin, ctx.site.id)
    end

    _made = MishkaAutomation.Evals.Provide.missing(ctx.site.id)
    view = open(admin)
    assert length(names(view)) == 20

    rename!("mishka_automation_eval_suites", "mishka_automation_eval_suites_gone")

    ExUnit.CaptureLog.capture_log(fn ->
      view |> element("[data-testid=evals-more] button") |> render_click()
      settled(view)
    end)

    assert has_element?(view, "[data-testid=load-more-error]")
    refute has_element?(view, "[data-testid=evals-error]")
    assert length(names(view)) == 20

    rename!("mishka_automation_eval_suites_gone", "mishka_automation_eval_suites")
    view |> element("[data-testid=load-more-retry]") |> render_click()
    settled(view)
    refute has_element?(view, "[data-testid=load-more-error]")
    assert length(names(view)) > 24
  end

  describe "who sees what" do
    test "a site admin reads their site, a master on All sites each suite with its site's name",
         ctx do
      played!(suite!(ctx.site, "probe.search"), [true, true, false])
      other = automation_site(%{})
      played!(suite!(other.site, "probe.search"), [true])

      view = open(admin(ctx))
      assert tile(view, "passing") =~ "66% 2 of 3 on the models in use"
      refute has_element?(view, "[data-testid=evals-row]", other.site.name)

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)
      assert tile(view, "passing") =~ "75% 3 of 4"
      assert tile(view, "full") =~ "n/a each site has its own"

      for site <- [ctx.site, other.site],
          do: assert(has_element?(view, "[data-testid=evals-row]", site.name))

      assert has_element?(view, "[data-testid=evals-run-all][disabled]")

      :ok = AdminSite.keep(master, ctx.site.id)
      view = open(master)
      assert tile(view, "passing") =~ "66% 2 of 3"
      refute has_element?(view, "[data-testid=evals-run-all][disabled]")
    end

    test "Evals opens it without Knowledge, and shows no row and no number of Knowledge", ctx do
      view = open(person(ctx, [@evals]))
      refute "Knowledge search" in names(view)
      refute has_element?(view, "[data-testid=evals-new]")
      refute has_element?(view, "[data-testid=evals-run-all]")

      both = person(ctx, [@evals, "admin:dashboard:automation:knowledge"])
      assert "Knowledge search" in names(open(both))
    end

    test "Checks and lessons is a link for who may open that page, and not there for others",
         ctx do
      link = "a[data-testid=evals-checks][href='#{Routes.checks_path()}']"
      assert ctx |> admin() |> open() |> has_element?(link)
      assert {:ok, _page, _html} = ctx |> admin() |> as() |> live(Routes.checks_path())
      refute ctx |> person([@evals]) |> open() |> has_element?("[data-testid=evals-checks]")
    end

    test "a person without Evals does not open it", ctx do
      reader = person(ctx, ["admin:dashboard:automation:knowledge"])
      assert {:error, {:redirect, _to}} = open(reader)
    end

    test "the switch hides the page and its menu entry", ctx do
      admin = admin(ctx)
      Application.put_env(:mishka_automation, :features, evals: false)
      on_exit(fn -> Application.delete_env(:mishka_automation, :features) end)

      assert {:error, {:live_redirect, %{to: to}}} = open(admin)
      assert to == Routes.overview_path()

      assert {:error, {:live_redirect, %{to: ^to}}} =
               open(admin, Routes.eval_suite_path("knowledge"))

      assert %{nav: false} =
               Enum.find(MishkaAutomationWeb.SidebarMenu.items(), &(&1.key == "automation.evals"))
    end
  end

  describe "a site with no example" do
    test "it says what a case is, with one button to the first suite, and no share anywhere",
         ctx do
      view = open(admin(ctx))

      assert text(view, "[data-testid=evals-strip-empty]") =~ "A case is one example"
      assert has_element?(view, "[data-testid=evals-first-case]")
      assert tile(view, "cases") =~ "0"
      assert tile(view, "passing") =~ "n/a nothing was checked yet"
      assert has_element?(view, "[data-testid=evals-run-all][disabled]")

      for share <- texts(view, "[data-testid=evals-row] [data-role=share]"),
          do: refute(share =~ "%")

      refute has_element?(view, "[data-testid=evals-row][data-tone=ok]")
    end

    test "a part with no suite is a pale row with why and no number", ctx do
      refute has_element?(open(admin(ctx)), "[data-testid=evals-later]")

      :ok = plug_in(:eval_subjects, __MODULE__.NoBuilder)
      view = open(admin(ctx))
      assert has_element?(view, "[data-testid=evals-later][data-part=builder]")

      assert text(view, "[data-testid=evals-not-built]") =~
               "Bots get their suite the day they are here"

      view = open(admin(ctx), Routes.evals_path(filter: "workflows"))
      refute has_element?(view, "[data-testid=evals-later]")
    end
  end

  describe "the numbers and the table" do
    test "what a failure stops goes over two lines in its column, and never under the buttons",
         ctx do
      safety = suite!(ctx.site, "automation.safety")
      view = open(admin(ctx))
      pill = row(safety) <> " [data-role=stops]"
      assert text(view, pill) == "New jobs and publishes with that model"
      assert has_element?(view, pill <> ".max-w-full")
      refute has_element?(view, pill <> ".whitespace-nowrap")
    end

    test "a suite whose part is not installed says so, with no share and out of the share of all",
         ctx do
      suite = suite!(ctx.site, "probe.search")
      played!(suite, [true])
      suite |> Ecto.Changeset.change(subject: "nobody.has_it") |> repo().update!()
      view = open(admin(ctx))

      assert text(view, row(suite) <> " [data-role=share]") == "n/a"
      assert text(view, row(suite) <> " [data-role=line]") == "not installed"
      assert has_element?(view, row(suite) <> " [data-testid=evals-row-run][disabled]")
      assert tile(view, "passing") =~ "n/a"
    end

    test "every share stands with its count, and each tile shows what it counts", ctx do
      suite = suite!(ctx.site, "probe.search")
      played!(suite, [true, true])
      ProbeEvals.play(fn _example -> {:ok, %{data: %{good: false}}} end)
      run!(suite)
      view = open(admin(ctx))

      assert tile(view, "worse") =~ "2 since the last change"
      assert text(view, "[data-testid=evals-worse-count]") == "2 cases in 1 suite"
      assert [_one, _two] = texts(view, "[data-testid=evals-broke]")

      press(view, "evals-tile-cases")
      assert text(view, "[data-testid=evals-drawer-cases]") =~ "written by hand2"

      press(view, "evals-tile-passing")
      assert text(view, "[data-testid=evals-drawer-suites]") =~ "0 of 2"

      press(view, "evals-tile-full")
      assert text(view, "[data-testid=evals-drawer-full]") =~ "No run of every suite yet"

      view |> element("[data-testid=evals-broke]", "example 0") |> render_click()
      assert text(view, "[data-testid=evals-drawer-broke]") =~ "so nothing was stopped"

      press(view, "evals-tile-worse")
      assert_patch(view, Routes.evals_path(filter: "failing"))
      assert [_only] = names(settled(view))
    end

    test "suites a site gets while the page is open stand where a reload has them", ctx do
      admin = admin(ctx)
      view = open(admin)
      before = names(view)
      assert [_one, _two, _three | _more] = before

      Application.fetch_env!(:mishka_cms_core, :repo)
      |> Ecto.Adapters.SQL.query!("DELETE FROM mishka_automation_eval_suites")

      assert length(MishkaAutomation.Evals.Provide.missing(ctx.site.id)) == length(before)

      # The page reads what it heard at most every two seconds; here at once.
      send(view.pid, Refresh.due_message())
      assert names(settled(view)) == before
      assert names(open(admin)) == before
    end

    test "each view keeps its suites and counts them, and the search finds a part's name", ctx do
      played!(suite!(ctx.site, "probe.search"), [true, false])
      view = open(admin(ctx))
      all = view |> settled() |> names()

      for {view_name, count} <- [{"failing", 1}, {"plugins", 0}, {"workflows", 0}] do
        view |> element("[data-testid=evals-view-#{view_name}]") |> render_click()
        assert length(names(settled(view))) == count
        assert text(view, "[data-testid=evals-view-#{view_name}]") =~ "#{count}"
      end

      view |> element("[data-testid=evals-clear]") |> render_click()
      assert view |> settled() |> names() == all

      send(view.pid, {:evals_q, "knowledge"})
      assert_patch(view, Routes.evals_path(q: "knowledge"))
      assert names(settled(view)) == ["Knowledge search"]
    end

    test "Show every suite empties the search box the words were typed in", ctx do
      view = open(admin(ctx))
      search = "[data-testid=evals-search]"

      view |> form(search <> " form") |> render_change(%{"form" => %{"q" => "no suite has this"}})
      settled(view)
      assert has_element?(view, search <> " input[name='form[q]'][value='no suite has this']")

      view |> element("[data-testid=evals-clear]") |> render_click()
      assert_patch(view, Routes.evals_path())
      refute has_element?(view, search <> " input[name='form[q]'][value^=no]")
    end

    test "the strip says how the latest run ended, whatever it was", ctx do
      suite = suite!(ctx.site, "probe.search")
      played!(suite, [true])
      admin = admin(ctx)

      for {changes, words} <- [
            {%{passed: true}, "Passed"},
            {%{passed: true, worse: 1}, "1 of 1"},
            {%{passed: false, passing: 0, worse: 0}, "0 of 1"},
            {%{state: :stopped, passed: nil}, "Stopped"},
            {%{state: :done, no_result: 1, passed: nil}, "Not checked"}
          ] do
        suite |> last_run() |> Ecto.Changeset.change(changes) |> repo().update!()
        assert text(open(admin), "[data-testid=evals-latest-pill]") == words
      end
    end
  end

  describe "what a person presses" do
    test "New suite makes one of the person's own, with the cases of another", ctx do
      from = suite!(ctx.site, "probe.search")
      played!(from, [true, true])
      admin = admin(ctx)
      view = open(admin)
      press(view, "evals-new")

      view
      |> form("#evals-new-window form")
      |> render_change(%{"form" => %{"subject" => "probe.search", "from" => "copy"}})

      for pale <- ~w(workflow bot),
          do: assert(has_element?(view, "#evals-new-window input[value=#{pale}][disabled]"))

      view
      |> form("#evals-new-window form")
      |> render_submit(%{
        "form" => %{
          "name" => "Refunds",
          "proves" => "It links the policy.",
          "subject" => "probe.search",
          "from" => "copy",
          "copy_of" => from.id
        }
      })

      assert [%{kind: :made, stops: :nothing} = made] =
               EvalSuite
               |> Ash.Query.filter(name == "Refunds")
               |> Ash.Query.load(:cases_count)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert made.cases_count == 2
      assert "Refunds" in names(settled(view))
      assert "Refunds" in names(open(admin))
    end

    test "New suite asks which tool it is about, for a site admin and for a master on All sites",
         ctx do
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      window = "#evals-new-window form"

      for {person, name} <- [{admin(ctx), "By an admin"}, {all_sites(), "By a master"}] do
        view = open(person)
        press(view, "evals-new")
        if name == "By a master", do: pick(view, "site_id", ctx.site.name)
        refute text(view, window) =~ "Which one?"

        values = %{"name" => name, "proves" => "It looks.", "subject" => "automation.tool"}
        view |> form(window, %{"form" => values}) |> render_change()
        assert text(view, window) =~ "Which one?"

        view |> form(window, %{"form" => values}) |> render_submit()
        assert made(ctx, name) == nil

        pick(view, "tests", "workflows.list")
        view |> form(window, %{"form" => values}) |> render_submit()
        assert %{kind: :made, tests: "workflows.list", workflow_id: nil} = made(ctx, name)
      end
    end

    # Types in a field that is searched and presses the option that reads `label`.
    defp pick(view, field, label) do
      list = "#evals-new-window [id^=search-select-][id$=-#{field}]"
      search = %{"filter" => field, "value" => label}
      view |> element(list) |> render_hook("relation_search", search)
      view |> element(list <> " [role=option]", label) |> render_click()
    end

    test "New suite tells a site with nothing to test from a search that finds nothing", ctx do
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      view = open(admin(ctx))
      press(view, "evals-new")
      window = "#evals-new-window form"
      list = "#evals-new-window [id^=search-select-][id$=-tests]"
      about = &(view |> form(window, %{"form" => %{"subject" => &1}}) |> render_change())
      search = &(view |> element(list) |> render_hook("relation_search", &1))

      about.("automation.prompt")
      view |> element(list) |> render_hook("relation_focus", %{"filter" => "tests"})
      assert text(view, list) =~ "This site has nothing of this kind yet"

      about.("automation.tool")
      search.(%{"filter" => "tests", "value" => "no such tool"})
      assert text(view, list) =~ "Nothing on this site has this name."
    end

    defp all_sites, do: create_user_with_permissions!(["admin:dashboard:*"])

    defp made(ctx, name) do
      EvalSuite
      |> Ash.Query.filter(name == ^name)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end

    test "a suite runs from its row and its end is said, with a link to its runs", ctx do
      suite = suite!(ctx.site, "probe.search")
      example!(suite, "one", input: %{"good" => true}, expect: ["probe.says"])
      view = open(admin(ctx))

      view |> element(row(suite) <> " [data-testid=evals-row-run]") |> render_click()
      assert render(view) |> unmarked() =~ "started: 1 case."

      :erlang.trace(view.pid, true, [:receive])
      drain!()
      assert render(view) |> unmarked() =~ "ran: 1 of 1 pass."

      # What is heard within two seconds of the last read is read once they are up.
      assert_receive {:trace, _view, :receive, :refresh_due}
      view = settled(view)
      assert text(view, row(suite) <> " [data-role=share]") == "100%"
    end

    test "Run every suite asks first, shows how far it is, and Stop the run ends it", ctx do
      played!(suite!(ctx.site, "probe.search"), [true, false])
      played!(suite!(ctx.site, "probe.once"), [true])
      admin = admin(ctx)
      view = open(admin)

      press(view, "evals-run-all")
      assert render(view) |> unmarked() =~ "3 cases of 2 suites run on the models in use."
      render_click(view, "question_confirm", %{})
      view = settled(view)

      assert text(view, "[data-testid=evals-strip-running]") =~ "Running every suite: 1 of 2"
      assert text(view, "[data-testid=evals-run-all]") == "Running 1 of 2"

      press(view, "evals-stop-all")
      render_click(view, "question_confirm", %{})
      view = settled(view)
      assert text(view, "[data-testid=evals-strip-ended]") =~ "stopped at suite 1 of 2"

      full = full_run!(ctx.site, admin)
      view = open(admin)
      strip = text(view, "[data-testid=evals-strip-ended]")
      assert strip =~ "Every suite ran: #{full.passing} of #{full.cases} cases pass"

      press(view, "evals-tile-full")
      assert text(view, "[data-testid=evals-full-passing]") == "2 of 3"
      assert text(view, "[data-testid=evals-full-cost]") == "$0.06"

      press(view, "evals-close-note")
      refute has_element?(view, "[data-testid=evals-strip-ended]")
    end

    test "the cost of a run with a model of no known price is said as a trial's is", ctx do
      played!(suite!(ctx.site, "probe.search"), [true])
      admin = admin(ctx)
      full = full_run!(ctx.site, admin)

      [run] =
        MishkaAutomation.EvalRun
        |> Ash.Query.filter(full_run_id == ^full.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      said = fn cost ->
        Ash.Seed.update!(run, %{cost: cost && Decimal.new(cost), unpriced: true})
        view = open(admin)
        strip = text(view, "[data-testid=evals-strip-ended]")
        press(view, "evals-tile-full")
        cost = text(view, "[data-testid=evals-full-cost]")
        assert strip =~ cost
        cost
      end

      assert said.(nil) == "What it costs isn't known: a model it asks has no price."
      assert said.("0.12") == "It cost at least $0.12: a model it asks has no price."
    end

    test "a suite that could not run is said, and the end is not green", ctx do
      played!(suite!(ctx.site, "probe.search"), [true])
      played!(suite!(ctx.site, "probe.once"), [true])
      ProbeEvals.refuse("probe.search", "Its model does not answer.")
      admin = admin(ctx)
      full_run!(ctx.site, admin)
      view = open(admin)

      strip = "[data-testid=evals-strip-ended]"
      assert text(view, strip) =~ "1 of 2 suites ran: 1 of 1 cases pass"
      assert text(view, strip) =~ "1 suite could not run, so it is not checked."
      assert has_element?(view, strip <> "[data-tone=warn]")
      assert tile(view, "full") =~ "1 could not run"

      press(view, "evals-show-each")
      assert text(view, "[data-testid=evals-full-ran]") == "1 of 2"
      assert text(view, "[data-testid=evals-full-could-not]") == "1"
      assert text(view, "[data-testid=evals-drawer-full]") =~ "Could not run"
    end

    test "a suite that could not run had its turn, and stays named after Stop", ctx do
      refused = suite!(ctx.site, "probe.search")
      played!(refused, [true])
      played!(suite!(ctx.site, "probe.once"), [true])
      admin = admin(ctx)
      {:ok, full} = Scope.create(EvalFullRun, :start, %{}, admin, ctx.site.id)
      [first | _second] = full.suite_ids

      Ash.Seed.seed!(
        MishkaAutomation.EvalRun,
        %{
          suite_id: first,
          site_id: ctx.site.id,
          full_run_id: full.id,
          why: "hand",
          state: :failed
        },
        tenant: ctx.site.id
      )

      view = open(admin)
      assert text(view, "[data-testid=evals-strip-running]") =~ "Running every suite: 2 of 2"

      press(view, "evals-stop-all")
      render_click(view, "question_confirm", %{})
      strip = view |> settled() |> text("[data-testid=evals-strip-ended]")
      assert strip =~ "stopped at suite 1 of 2"
      assert strip =~ "1 suite could not run, so it is not checked."
    end

    test "a sample is counted as one, not as written by hand", ctx do
      suite = suite!(ctx.site, "probe.search")
      played!(suite, [true, true])
      [one | _more] = examples(suite)
      Ash.Seed.update!(one, %{source: "samples"})
      view = open(admin(ctx))
      press(view, "evals-tile-cases")
      drawer = text(view, "[data-testid=evals-drawer-cases]")
      assert drawer =~ "written by hand1"
      assert drawer =~ "samples1"
    end

    test "a person with the settings of Automation keeps the night, others read it", ctx do
      admin = admin(ctx)
      view = open(admin)
      assert has_element?(view, "[data-testid=evals-when-night][data-how=on]")
      press(view, "evals-when-edit")
      assert text(view, "#evals-when-window") =~ "From 0 to 1,000 US dollars. It stops when"

      view
      |> form("#evals-when-window form")
      |> render_submit(%{
        "form" => %{"night" => "true", "hour" => "4", "tell" => "both", "tool" => "false"}
      })

      assert Night.of(ctx.site.id) == %{
               on?: true,
               hour: 4,
               cap: Decimal.new(3),
               tell: :both,
               on_tool?: false,
               on_plugin?: true
             }

      assert text(view, "[data-testid=evals-when-night]") =~ "04:00"
      assert has_element?(view, "[data-testid=evals-when-tool][data-how=off]")
      assert has_element?(view, "[data-testid=evals-when-plugin][data-how=on]")

      view = open(person(ctx, @writes))
      assert has_element?(view, "[data-testid=evals-when-edit][disabled]")
    end

    test "the locked switch of When evals run stays on whatever else is pressed and saved", ctx do
      view = open(admin(ctx))
      press(view, "evals-when-edit")
      locked = "#evals-when-window input[type=checkbox][name='form[prompt]']"
      assert has_element?(view, locked <> "[checked][disabled]")

      for {field, value} <- [night: "false", tool: "false", plugin: "false", night: "true"] do
        view |> form("#evals-when-window form", form: %{field => value}) |> render_change()
        assert has_element?(view, locked <> "[checked][disabled]"), "off after #{field}"
      end

      view |> form("#evals-when-window form") |> render_submit()

      assert %{on?: true, on_tool?: false, on_plugin?: false} = Night.of(ctx.site.id)
      assert has_element?(view, "[data-testid=evals-when-prompt][data-how=always]")
      press(view, "evals-when-edit")
      assert has_element?(view, locked <> "[checked][disabled]")
    end

    test "an extension's subject has its row and its share with no line of the page, and no place in New suite until it brings a form for its cases",
         ctx do
      :ok = plug_in(:eval_subjects, OutsideShop.Evals.Hooks.Subjects)
      :ok = plug_in(:checks, OutsideShop.Evals.Hooks.Checks)
      on_exit(&OutsideShop.reset/0)

      suite = suite!(ctx.site, "outside_shop.search")
      expect = [{"outside_shop.in_stock", %{least: 1}}]

      for words <- ["raincoat", "red shoes"],
          do: example!(suite, words, input: %{"words" => words}, expect: expect)

      run!(suite)

      view = open(admin(ctx))
      assert "Shop search" in names(view)
      assert text(view, row(suite)) =~ "1 of 2"

      press(view, "evals-new")
      assert has_element?(view, "#evals-new-window input[value='knowledge.search']")
      refute has_element?(view, "#evals-new-window input[value='outside_shop.search']")
    end

    test "a full run is refused to who only reads Evals", ctx do
      played!(suite!(ctx.site, "probe.search"), [true])

      assert {:error, %Ash.Error.Forbidden{}} =
               Scope.create(EvalFullRun, :start, %{}, person(ctx, [@evals]), ctx.site.id)
    end
  end

  defp repo, do: Application.fetch_env!(:mishka_cms_core, :repo)
end
