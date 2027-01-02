# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PeoplePageTest do
  @moduledoc """
  People (#32) and one person (#62): the table lists the site's people with their roles, what
  they made and the cards waiting for them, a page at a time, kept by words, project and kind; a
  site admin reads only their site, a master the site picked or every site with its name, and a
  master is "A master" to a site's people; the reader's own row says "You". Give access, a role's
  Edit and Remove from Automation each have Undo, and a person of another site is not here.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{People, ProjectMember, Removal, Wait}
  alias MishkaAutomation.People.{AccessForm, Roster}
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Test.{HubPageCase, Knowledge}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.People.Show
  alias MishkaAutomationWeb.People.{Page, Parts}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/people"
  @workflow "admin:dashboard:automation:workflow"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    %{admin: admin, workflow: workflow, project_id: workflow.project_id}
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp rename!(from, to) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    Ecto.Adapters.SQL.query!(repo, "ALTER TABLE #{from} RENAME TO #{to}")
  end

  # A person's page reads the person first and their panels after, so it waits for both.
  defp open(conn, path \\ @path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end

  # Opens People while a table its three reads need is gone: the page's own and the two of its list.
  # They fail side by side, and a page that failed drops its list, which ends the list's reads
  # wherever they are: in the middle of a query that takes the test's one connection along. So each
  # read waits at its failed query until the others are there too, and goes on once the one before
  # it has ended: a read that is ended then is ended while it waits, never in a query.
  defp open_failing(conn) do
    test = self()
    handler = "people-failing-#{System.unique_integer([:positive])}"

    :telemetry.attach(handler, [:mishka_automation, :repo, :query], &__MODULE__.hold/4, test)
    {:ok, view, _html} = live(conn, @path)

    readers =
      for _read <- 1..3 do
        assert_receive {:query_failed, reader}
        reader
      end

    :telemetry.detach(handler)

    for reader <- readers do
      ref = Process.monitor(reader)
      send(reader, :go)
      assert_receive {:DOWN, ^ref, :process, ^reader, _reason}
    end

    settled(view)
  end

  @doc false
  def hold(_event, _times, %{result: {:error, _missing}}, test) do
    send(test, {:query_failed, self()})

    receive do
      :go -> :ok
    end
  end

  def hold(_event, _times, _query, _test), do: :ok

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))
  end

  # The entries Activity shows, each as its kind and its id.
  defp acts(view) do
    for entry <-
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-testid=person-act-entry]"),
        [kind] = LazyHTML.attribute(entry, "data-kind"),
        [id] = LazyHTML.attribute(entry, "phx-value-id"),
        do: {kind, id}
  end

  defp person!(ctx, role \\ :runner, may_answer \\ false, site \\ nil) do
    site = site || ctx.site
    person = create_user_with_permissions!([@workflow], site_id: site.id)

    if role, do: role!(ctx, person, role, may_answer, site)
    person
  end

  defp role!(ctx, person, role, may_answer, site) do
    AccessForm
    |> Ash.Changeset.for_create(
      :save,
      %{user_id: person.id, project_id: ctx.project_id, role: role, may_answer: may_answer},
      actor: ctx.admin,
      tenant: site.id
    )
    |> Ash.create!()
  end

  defp card!(ctx, asked, look \\ %{}) do
    %{workflow_id: ctx.workflow.id}
    |> start_run!(actor: ctx.admin, tenant: ctx.site.id)
    |> card_of!(ctx, asked, look)
  end

  defp card_of!(run, ctx, asked, look \\ %{}) do
    Wait
    |> Ash.Changeset.for_create(
      :open,
      %{
        run_id: run.id,
        step_id: "ask",
        kind: :decision,
        purpose: if(look == %{}, do: :step, else: :review),
        decision:
          Map.merge(
            %{
              "kind" => "approval",
              "prompt" => "Send the newsletter",
              "answered_by" => asked
            },
            look
          )
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp level_card!(ctx, asker) do
    Wait
    |> Ash.Changeset.for_create(
      :open_level,
      %{
        workflow_id: ctx.workflow.id,
        title: "Raise the digest to L2",
        asked: ["user:" <> ctx.admin.id],
        decision: %{
          "kind" => "approval",
          "asked_by_id" => asker.id,
          "asked_by" => People.display(asker.email)
        }
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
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

  # Opens `path` with every timer the new processes set traced, and waits until the page's own
  # process has been told about all of them.
  defp open_traced(conn, path) do
    session = :trace.session_create(:people_timers, self(), [])
    on_exit(fn -> :trace.session_destroy(session) end)
    _ = :trace.function(session, {:erlang, :send_after, :_}, true, [])
    _ = :trace.function(session, {:erlang, :start_timer, :_}, true, [])
    _ = :trace.process(session, :new_processes, true, [:call])

    {:ok, view, _html} = live(conn, path)
    settled(view)

    ref = :trace.delivered(session, view.pid)
    assert_receive {:trace_delivered, _pid, ^ref}
    view
  end

  defp countdown_of(view, selector) do
    [time] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(selector)
      |> Enum.to_list()

    {LazyHTML.attribute(time, "phx-hook"), LazyHTML.attribute(time, "datetime")}
  end

  defp name(user), do: People.display(user.email)

  # Runs `fun`, waits until `view` has read what it changed, and answers what `fun` answered with
  # the table of each query the page made meanwhile, its tasks' among them.
  defp reads_of(view, fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    event = repo.config()[:telemetry_prefix] ++ [:query]
    settled = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
    handler = "people-reads-#{inspect(self())}"
    :ok = :telemetry.attach(handler, event, &__MODULE__.read/4, {self(), view.pid})

    result = fun.()
    assert_receive {_event, ^settled, _measurements, _metadata}
    settled(view)
    :telemetry.detach(handler)

    {result, sources([])}
  end

  @doc false
  def read(_event, _measurements, %{source: source}, {test, page}) do
    if page in [self() | Process.get(:"$callers", [])], do: send(test, {:page_read, source})
  end

  defp sources(read) do
    receive do
      {:page_read, source} -> sources([source | read])
    after
      0 -> Enum.reverse(read)
    end
  end

  defp runs_shown(view) do
    {number, ""} =
      view
      |> element("[data-testid=person-stat-runs] [data-role=value]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.trim()
      |> Integer.parse()

    number
  end

  test "the head leads to Projects for who may open them, and nobody else", ctx do
    projects = "[data-testid=people-open-projects][href='#{Routes.projects_path()}']"

    keeper =
      create_user_with_permissions!(["admin:dashboard:automation:project"], site_id: ctx.site.id)

    assert keeper |> as() |> open() |> has_element?(projects)
    refute ctx |> person!() |> as() |> open() |> has_element?(projects)

    {:ok, view, _html} = keeper |> as() |> live(Routes.projects_path())
    crumbs = "[data-testid=page-crumbs] a[href='#{Routes.people_path()}']"
    assert has_element?(view, crumbs, "People")

    # A phone's bar names People there, so the page says its own name.
    refute has_element?(view, "[data-testid=page-head] h1[class*='sr-only']")
  end

  describe "the table" do
    test "lists the site's people with their roles and cards, the reader as You", ctx do
      runner = person!(ctx, :runner, true)
      quiet = person!(ctx, :viewer)
      card!(ctx, ["role:runner"])

      view = open(as(ctx.admin))
      rows = texts(view, "[data-testid=people-row]")

      assert Enum.any?(rows, &(&1 =~ "You" and &1 =~ "Full access to Automation"))
      assert Enum.any?(rows, &(&1 =~ name(runner) and &1 =~ "1 waiting"))
      assert Enum.any?(rows, &(&1 =~ name(quiet) and &1 =~ "cannot answer"))

      assert has_element?(view, "[data-testid=people-wait]", "Send the newsletter")
      assert has_element?(view, "[data-testid=people-wait] [phx-hook=Countdown]")
      assert has_element?(view, "[data-testid=people-stat-waiting] [data-role=value]", "1")
      assert has_element?(view, "[data-testid=people-role-viewer]", "1 person")
    end

    test "a waiting card's time left is the browser's countdown, drawn from its end and never ticked by the page",
         ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])

      view = open_traced(as(ctx.admin), @path)

      assert {["Countdown"], [iso]} = countdown_of(view, "[data-testid=people-wait] time")
      assert {:ok, _end, 0} = DateTime.from_iso8601(iso)
      assert timers_of(view.pid) -- [:sidebar_status_tick] == []
      assert has_element?(view, "[data-testid=people-row]", name(runner))
    end

    test "a run a person starts moves their active-now dot and their runs without a reload",
         ctx do
      runner = person!(ctx, :runner)
      view = open(as(ctx.admin))
      row = "[data-testid=people-row][data-person=\"#{runner.id}\"]"

      refute has_element?(view, row <> " [title='active now']")
      assert texts(view, row <> " [data-role=runs]") == ["0"]

      ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
      start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)
      assert_receive {_event, ^ref, _measurements, _metadata}
      render_async(view)

      assert has_element?(view, row <> " [title='active now']")
      assert texts(view, row <> " [data-role=runs]") == ["1"]
    end

    test "Waiting on people shows a skeleton while it reads, never a false zero", ctx do
      {:ok, view, html} = live(as(ctx.admin), @path)
      assert html =~ ~s(data-testid="people-waits-loading")
      refute html =~ "Nobody is waited on"
      refute html =~ "0 cards"

      render_async(view)
      assert has_element?(view, "[data-testid=people-waits-count]")
      refute has_element?(view, "[data-testid=people-waits-loading]")
    end

    test "shows the loading look until its read lands, and Try again after a failed read",
         ctx do
      {:ok, view, html} = live(as(ctx.admin), @path)
      refute html =~ "0 of 0 people"
      refute html =~ "0 people"
      assert html =~ ~s(data-role="count-loading")

      render_async(view)
      assert has_element?(view, "[data-testid=people-foot]", "people")
      assert has_element?(view, "[data-testid=people-roles] [data-role=count]")
      refute has_element?(view, "[data-role=count-loading]")

      rename!("mishka_automation_projects", "mishka_automation_projects_gone")
      capture_log(fn -> send(self(), {:view, open_failing(as(ctx.admin))}) end)
      assert_received {:view, view}

      assert has_element?(view, "[data-testid=people-error]", "could not be read")
      refute has_element?(view, "[data-testid=people-foot]")
      refute has_element?(view, "[data-testid=people-loading]")
      refute has_element?(view, "[data-testid=people-stats-loading]")
      refute has_element?(view, "[data-role=count-loading]")

      rename!("mishka_automation_projects_gone", "mishka_automation_projects")
      view |> element("[data-testid=people-retry]") |> render_click()
      settled(view)

      refute has_element?(view, "[data-testid=people-error]")
      assert has_element?(view, "[data-testid=people-foot]", "people")
      assert has_element?(view, "[data-testid=people-roles] [data-role=count]")
    end

    test "is kept by kind and by words, and says so when nobody matches", ctx do
      approver = person!(ctx, :runner, true)
      viewer = person!(ctx, :viewer)

      view = open(as(ctx.admin), @path <> "?filter=approvers")
      rows = texts(view, "[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(approver)))
      refute Enum.any?(rows, &(&1 =~ name(viewer)))

      view |> element("[data-testid=people-kind-makers]") |> render_click()
      assert_patch(view, @path <> "?filter=makers")

      view = open(as(ctx.admin), @path <> "?q=nobody-like-this")
      assert has_element?(view, "[data-testid=people-empty]", "nobody-like-this")
      view |> element("[data-testid=people-clear]") |> render_click()
      assert_patch(view, @path)
    end

    test "Show everyone empties the search box and the project that were picked", ctx do
      view = open(as(ctx.admin))
      search = "[data-testid=people-search]"
      project = "[data-testid=people-project] input[name='form[project]']"

      view
      |> form("[data-testid=people-project] form")
      |> render_change(%{"form" => %{"project" => ctx.project_id}})

      view |> form(search <> " form") |> render_change(%{"form" => %{"q" => "nobody-like-this"}})
      settled(view)
      assert has_element?(view, search <> " input[name='form[q]'][value='nobody-like-this']")
      assert has_element?(view, project <> "[value='#{ctx.project_id}']")

      view |> element("[data-testid=people-clear]") |> render_click()
      assert_patch(view, @path)
      refute has_element?(view, search <> " input[name='form[q]'][value^=nobody]")
      assert has_element?(view, project <> "[value=all]")
    end

    test "opened from an address with a project, the Project box names it", ctx do
      project =
        Ash.get!(MishkaAutomation.Project, ctx.project_id, actor: ctx.admin, tenant: ctx.site.id)

      view = open(as(ctx.admin), @path <> "?project=" <> project.id)

      assert has_element?(view, "[data-testid=people-project] input[value='#{project.name}']")
      refute has_element?(view, "[data-testid=people-project] input[value='All projects']")
    end

    test "the Project box lists the projects a person may see, and names only those", ctx do
      ops = create_project!(%{name: "Harbour works"}, actor: ctx.admin, tenant: ctx.site.id)
      person = person!(ctx)
      master = create_user_with_permissions!(["admin:dashboard:*"])

      listed? = fn user ->
        user |> Page.projects() |> Enum.any?(&(unmarked(elem(&1, 0)) =~ "Harbour works"))
      end

      assert listed?.(ctx.admin)
      assert listed?.(master)
      refute listed?.(person)
      assert length(Page.projects(person)) == 2

      box = "[data-testid=people-project] input"
      view = open(as(person), @path <> "?project=" <> ops.id)
      refute render(view) =~ "Harbour works"
      refute has_element?(view, box <> "[value='All projects']")

      view = open(as(ctx.admin), @path <> "?project=" <> ops.id)
      assert has_element?(view, box <> "[value='Harbour works']")
    end

    test "a role in a project the reader may not see is counted, never named", ctx do
      ops = create_project!(%{name: "Harbour works"}, actor: ctx.admin, tenant: ctx.site.id)
      reader = person!(ctx)
      other = person!(ctx)
      role!(%{ctx | project_id: ops.id}, other, :publisher, false, ctx.site)

      shaped = Page.person(reader, other.id).person
      refute shaped.role_text =~ "Harbour works"
      refute Enum.any?(Page.extras(shaped), &(&1 =~ "Harbour works"))

      view = open(as(reader), @path <> "/" <> other.id)
      refute render(view) =~ "Harbour works"
      assert has_element?(view, "[data-testid=person-roles-more]", words("and 1 more"))

      view = open(as(ctx.admin), @path <> "/" <> other.id)
      assert render(view) =~ "Harbour works"
      refute has_element?(view, "[data-testid=person-roles-more]")
    end

    test "the Project box names a project the address picks, on a site with many", ctx do
      for n <- 1..20,
          do: create_project!(%{name: "Area #{n + 10}"}, actor: ctx.admin, tenant: ctx.site.id)

      last = create_project!(%{name: "Zebra"}, actor: ctx.admin, tenant: ctx.site.id)
      box = "[data-testid=people-project] input"

      view = open(as(ctx.admin), @path <> "?project=" <> last.id)
      assert has_element?(view, box <> "[value='Zebra']")

      view = open(as(ctx.admin))
      render_patch(view, @path <> "?project=" <> last.id)
      settled(view)
      assert has_element?(view, box <> "[value='Zebra']")
    end

    test "is read a page at a time", ctx do
      for _ <- 1..11, do: person!(ctx)

      view = open(as(ctx.admin))
      assert length(texts(view, "[data-testid=people-row]")) == 10
      assert has_element?(view, "[data-testid=people-foot]", words("10 of 12 people"))

      view |> element("[data-testid=people-more]") |> render_click()
      render_async(view)
      rows = texts(view, "[data-testid=people-row] [data-role=name]")

      in_order =
        for row <- Page.rows(ctx.admin, %{}, 0, 50), do: if(row.me?, do: "You", else: row.name)

      assert length(rows) == 12 and rows == in_order
      refute has_element?(view, "[data-testid=people-more]")
    end

    test "a change reads and draws the row it moves and no other, for a master on All sites too",
         ctx do
      for reader <- [as(ctx.admin), ctx.conn] do
        [runner, other] = for _ <- 1..2, do: person!(ctx)
        view = open(reader)
        shown = &"[data-testid=people-row][data-person=\"#{&1.id}\"]"
        assert has_element?(view, shown.(other))

        # Written past the resource, so no change is heard of the other person's name.
        Ash.Seed.update!(other, %{name: "Renamed quietly"})

        {_run, read} =
          reads_of(view, fn ->
            start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)
          end)

        assert texts(view, shown.(runner) <> " [data-role=runs]") == ["1"]
        refute has_element?(view, shown.(other), "Renamed quietly")

        assert Enum.sort(read) == [
                 nil,
                 "mishka_automation_project_members",
                 "mishka_automation_runs",
                 "users"
               ]
      end
    end

    test "who gets a role slides in on the list of their kind, and on no other", ctx do
      for {kind, comes?} <- [{"approvers", true}, {"makers", false}] do
        person = person!(ctx, nil)
        view = open(as(ctx.admin), @path <> "?filter=" <> kind)
        row = "[data-testid=people-row][data-person=\"#{person.id}\"]"
        refute has_element?(view, row)

        reads_of(view, fn -> role!(ctx, person, :runner, true, ctx.site) end)
        assert has_element?(view, row) == comes?
      end
    end

    test "a card moves whom it waits for, its answer too, with no reload", ctx do
      runner = person!(ctx, :runner, true)
      viewer = person!(ctx, :viewer)
      run = start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)
      view = open(as(ctx.admin))
      row = "[data-testid=people-row][data-person=\"#{runner.id}\"]"
      assert has_element?(view, row, "none waiting")

      {card, _read} = reads_of(view, fn -> card_of!(run, ctx, ["role:runner"]) end)
      assert has_element?(view, row, "1 waiting")
      assert has_element?(view, "[data-person=\"#{viewer.id}\"]", "cannot answer")

      view = open(as(ctx.admin))
      assert has_element?(view, row, "1 waiting")

      reads_of(view, fn ->
        card
        |> Ash.Changeset.for_update(:close, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.update!()
      end)

      assert has_element?(view, row, "none waiting")
    end

    test "who gets a first workflow slides in on the makers' list", ctx do
      writer = person!(ctx, :editor)
      view = open(as(ctx.admin), @path <> "?filter=makers")
      row = "[data-testid=people-row][data-person=\"#{writer.id}\"]"
      refute has_element?(view, row)

      reads_of(view, fn ->
        ctx.workflow
        |> Ash.Changeset.for_update(:hand_over, %{owner_id: writer.id},
          authorize?: false,
          tenant: ctx.site.id
        )
        |> Ash.update!()
      end)

      assert has_element?(view, row)
    end

    test "Show more after a live change still adds the next page", ctx do
      for _ <- 1..11, do: person!(ctx)
      view = open(as(ctx.admin))

      person!(ctx)
      render_async(view)
      view |> element("[data-testid=people-more]") |> render_click()
      render_async(view)

      assert length(texts(view, "[data-testid=people-row]")) == 13
    end

    test "Made counts a person's workflows and the notes others may read, on their site and on All sites",
         ctx do
      writer = person!(ctx, :editor)
      shelf = Knowledge.memory!(ctx.site)
      made = "[data-testid=people-row][data-person=\"#{writer.id}\"]"
      assert has_element?(open(as(ctx.admin)), made, "nothing yet")

      for kept <- [
            %{state: :fresh},
            %{state: :old},
            %{state: :archived},
            %{state: :needs_approval},
            %{state: :fresh, scope: :personal, owner_id: writer.id}
          ],
          do:
            shelf
            |> Knowledge.note!(actor: writer, authorize?: false)
            |> Ash.Seed.update!(Map.merge(%{scope: :site, owner_id: nil}, kept))

      for reader <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
        view = open(as(reader))
        assert view |> element(made) |> render() |> unmarked() =~ "2 notes"
        refute has_element?(view, made, "nothing yet")
      end
    end

    test "the first read costs the same queries for many people as for few", ctx do
      first = fn ->
        {MishkaAutomation.People.Tiles.compute(ctx.site.id), Page.projects(ctx.admin),
         Page.rows(ctx.admin, %{kind: "all"}, 0, Page.per())}
      end

      card!(ctx, ["role:runner"])
      {{numbers, _projects, _rows}, few} = queries(first)

      for _ <- 1..12, do: person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])
      {{many_numbers, _projects, rows}, many} = queries(first)

      assert many_numbers.all == numbers.all + 12
      assert many_numbers.waiting == numbers.waiting + 1
      assert length(rows) == Page.per()
      assert many == few
      assert length(many) <= 10
    end

    test "a page of the table counts each row's cards in its own query, for few or many people",
         ctx do
      card!(ctx, ["role:runner"])
      runners = for _ <- 1..2, do: person!(ctx, :runner, true)

      {_few_rows, few} = queries(fn -> Page.rows(ctx.admin, %{kind: "all"}, 0, Page.per()) end)
      runners = runners ++ for _ <- 1..12, do: person!(ctx, :runner, true)
      {rows, many} = queries(fn -> Page.rows(ctx.admin, %{kind: "all"}, 0, Page.per()) end)

      assert many == few
      refute "mishka_automation_waits" in many
      ids = MapSet.new(runners, & &1.id)

      assert [_ | _] = shown = Enum.filter(rows, &(&1.id in ids))
      assert Enum.all?(shown, &(&1.waiting == 1))
    end

    test "with nobody waited on says so", ctx do
      view = open(as(ctx.admin))
      assert has_element?(view, "[data-testid=people-waits-empty]")
    end

    test "says who asked a level card, a master as \"A master\" to a site's admin", ctx do
      publisher = person!(ctx, :publisher, true)
      master = create_user_with_permissions!(["admin:dashboard:*"])
      level_card!(ctx, publisher)
      level_card!(ctx, master)

      froms = ctx.admin |> as() |> open() |> texts("[data-testid=people-wait]")

      assert Enum.any?(froms, &(unmarked(&1) =~ "asked by " <> name(publisher)))
      assert Enum.any?(froms, &(unmarked(&1) =~ "asked by A master"))
      refute Enum.any?(froms, &(unmarked(&1) =~ name(master)))
    end

    test "a person whose role sends them no card, named on a card, may answer that card", ctx do
      named = person!(ctx, :viewer, false)
      card!(ctx, ["user:" <> named.id])

      rows = ctx.admin |> as() |> open() |> texts("[data-testid=people-row]")
      row = Enum.find(rows, &(&1 =~ name(named)))
      assert row =~ "only cards naming them"
      assert row =~ "1 waiting"
      refute row =~ "cannot answer"

      view = open(as(ctx.admin), @path <> "/" <> named.id)
      assert has_element?(view, "[data-testid=person-stat-answered]", "1 names them")
      refute has_element?(view, "[data-testid=person-stat-answered]", "cannot answer")
      assert has_element?(view, "[data-testid=person-card]", "Send the newsletter")
    end

    test "a person's number and their Has to answer leave out what they can only read, and say how many",
         ctx do
      runner = person!(ctx, :runner, true)
      master = create_user_with_permissions!(["*"])
      card = card!(ctx, ["role:runner"])

      # What a master did on the site puts them among its people.
      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: ctx.workflow.id},
          master,
          ctx.site.id
        )

      agents = %{"tool" => "blog:post:update", "acts_as" => master.id}
      own_ask = Map.put(card.decision, "not_by", ctx.admin.id)

      for changes <- [
            %{purpose: :hub, decision: agents, acts_with: ["*"]},
            %{decision: own_ask}
          ] do
        fresh = %{id: Ash.UUIDv7.generate(), key: Ash.UUIDv7.generate()}

        card
        |> Map.merge(Map.put(fresh, :asked, ["user:" <> ctx.admin.id]))
        |> Generator.past_card(changes)
        |> List.wrap()
        |> Generator.seed_all()
      end

      seen = fn person, reader ->
        AdminSite.keep(reader, ctx.site.id)
        view = open(as(reader), @path <> "/" <> person.id)

        {texts(view, "[data-testid=person-card]"), texts(view, "[data-testid=person-only-read]"),
         Page.person(reader, person.id)}
      end

      # A site's admin: two of the three they can only read.
      assert {[answers], ["2 more you can only read"], %{waiting: 1, only_read: 2}} =
               seen.(ctx.admin, ctx.admin)

      assert answers =~ "Send the newsletter"

      assert {[_one], ["2 more they can only read"], %{waiting: 1}} = seen.(ctx.admin, master)

      # A master answers what is theirs and what the admin asked; one a role reaches has their one card.
      assert {[_, _, _], [], %{waiting: 3, only_read: 0}} = seen.(master, master)
      assert {[_one], [], %{waiting: 1, only_read: 0}} = seen.(runner, ctx.admin)

      view = open(as(ctx.admin))
      row = view |> texts("[data-testid=people-row]") |> Enum.find(&(&1 =~ "You"))
      assert row =~ "1 waiting"

      # The tile counts the site's, and says so.
      tile = "[data-testid=people-stat-waiting]"
      assert has_element?(view, tile <> "[title*='card of the site'] [data-role=value]", "3")
    end

    test "the access tile's note counts the removed people the table lists", ctx do
      leaver = person!(ctx, :editor, true)

      {:ok, _removal} =
        MishkaAutomation.Scope.create(
          Removal,
          :remove,
          %{user_id: leaver.id, reason: "Left"},
          ctx.admin,
          ctx.site.id
        )

      view = open(as(ctx.admin))
      [tile] = texts(view, "[data-testid=people-stat-access]")

      assert [_tile, access, listed] =
               Regex.run(~r/(\d+)\D+(\d+) in the list, with 1 removed/, tile)

      assert String.to_integer(listed) == String.to_integer(access) + 1

      assert has_element?(view, "[data-testid=people-row]", words(name(leaver)))
    end

    test "two masters a site's admin cannot name differ by what they made", ctx do
      maker = create_user_with_permissions!(["admin:dashboard:*"])
      runner = create_user_with_permissions!(["admin:dashboard:*"])

      for master <- [maker, runner] do
        {:ok, _run} =
          MishkaAutomation.Scope.create(
            MishkaAutomation.Run,
            :start,
            %{workflow_id: ctx.workflow.id},
            master,
            ctx.site.id
          )
      end

      live_workflow(%{"type" => "manual"}, site: ctx.site, admin: maker)

      masters =
        ctx.admin
        |> as()
        |> open()
        |> texts("[data-testid=people-row] [data-role=role]")
        |> Enum.filter(&(&1 =~ "A master of every site"))

      assert [_, _] = masters
      assert length(Enum.uniq(masters)) == 2
      assert Enum.all?(masters, &(&1 =~ "last seen"))
    end
  end

  describe "who reads whom" do
    setup do
      other = create_site!(name: "shop")
      %{admin: there, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: other)
      %{other: other, there: there, there_workflow: workflow}
    end

    test "a site admin reads only their site; a master on All sites every site with its name",
         ctx do
      view = open(as(ctx.admin))
      refute Enum.any?(texts(view, "[data-testid=people-row]"), &(&1 =~ name(ctx.there)))

      view = open(ctx.conn)
      rows = texts(view, "[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(ctx.there) and &1 =~ "shop"))
      assert Enum.any?(rows, &(&1 =~ name(ctx.admin)))
    end

    test "a master on a picked site reads that site alone", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = AdminSite.keep(master, ctx.site.id)

      rows = master |> as() |> open() |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(ctx.admin)))
      refute Enum.any?(rows, &(&1 =~ name(ctx.there)))
    end

    test "a master who acted on the site is a master to its people", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: ctx.workflow.id},
          master,
          ctx.site.id
        )

      rows = ctx.admin |> as() |> open() |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ ~r/A master\s+A master of every site/))
      refute Enum.any?(rows, &(unmarked(&1) =~ name(master)))
    end

    test "a search finds a master by what its reader sees of them", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      master = Ash.Seed.update!(master, %{name: "Quentin Zabel"})

      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: ctx.workflow.id},
          master,
          ctx.site.id
        )

      address = to_string(master.email)

      search = fn conn, text ->
        conn
        |> open(@path <> "?" <> URI.encode_query(q: text))
        |> texts("[data-testid=people-row]")
        |> Enum.map(&unmarked/1)
      end

      for text <- [address, "zabel"] do
        assert search.(as(ctx.admin), text) == []
        assert People.Roster.matched(ctx.site.id, %{q: text, reader: ctx.admin}) == 0
        assert [row] = search.(ctx.conn, text)
        assert row =~ "Quentin Zabel"
      end

      assert [row] = search.(as(ctx.admin), "master")
      assert row =~ "A master of every site"
      refute row =~ "Zabel"
    end

    test "a person of another site is not here", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.there.id)
      assert has_element?(view, "[data-testid=person-not-found]")
    end
  end

  describe "Give access" do
    test "gives a person a role, opens them from its toast, and Undo takes it away", ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
      view = open(as(ctx.admin))

      view |> element("[data-testid=people-give]") |> render_click()
      assert may_answer_on?(view)

      send(
        view.pid,
        {:form_saved, :create, saved(ctx, %{user_id: newcomer.id, role: :editor})}
      )

      render_async(view)
      assert has_element?(view, "[data-testid=people-row]", name(newcomer))
      assert render(view) =~ "has a role in Automation now"

      send(view.pid, {:toast_undo, {:access, last_saved()}})
      render_async(view)
      refute member(ctx, newcomer)
    end
  end

  describe "Budget a month in Give access" do
    test "is asked with 10 of whoever may set one, and saved with the role; Undo takes both back",
         ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
      view = open(as(ctx.admin))
      view |> element("[data-testid=people-give]") |> render_click()
      assert [10] = view |> asked_budget() |> Enum.map(&trunc/1)

      saved = saved(ctx, %{user_id: newcomer.id, role: :runner, budget: 0})
      assert Decimal.equal?(budget_of(ctx, newcomer).cap, 0)

      view = open(as(ctx.admin), @path <> "/#{newcomer.id}")
      assert has_element?(view, "[data-testid=person-stat-spend]", "$0")

      raised = saved(ctx, %{user_id: newcomer.id, role: :runner, budget: 25})
      assert Decimal.equal?(budget_of(ctx, newcomer).cap, 25)
      assert :ok = AccessForm.undo(raised, ctx.admin)
      assert Decimal.equal?(budget_of(ctx, newcomer).cap, 0)

      assert :ok = AccessForm.undo(saved, ctx.admin)
      refute budget_of(ctx, newcomer)
      refute member(ctx, newcomer)
    end

    test "a word that is no number is refused in one sentence", ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)

      refused = fn budget ->
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 AccessForm
                 |> Ash.Changeset.for_create(
                   :save,
                   %{
                     user_id: newcomer.id,
                     project_id: ctx.project_id,
                     role: :runner,
                     budget: budget
                   },
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )
                 |> Ash.create()

        errors
      end

      assert [%{field: :budget, message: typed}] = refused.("10abc")
      refute typed == "This is needed."
      assert [%{field: :budget, message: "This is needed."}] = refused.("")
    end

    test "250 is the most, and a role alone sets none", ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)

      assert {:error, %Ash.Error.Invalid{errors: [%{field: :budget}]}} =
               AccessForm
               |> Ash.Changeset.for_create(
                 :save,
                 %{user_id: newcomer.id, project_id: ctx.project_id, role: :runner, budget: 251},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      saved(ctx, %{user_id: newcomer.id, role: :runner})
      refute budget_of(ctx, newcomer)
    end

    defp asked_budget(view) do
      for input <-
            view
            |> render()
            |> LazyHTML.from_fragment()
            |> LazyHTML.query("input[name$='[budget]']"),
          value <- LazyHTML.attribute(input, "value"),
          {number, ""} <- [Float.parse(value)],
          do: number
    end

    defp budget_of(ctx, person) do
      MishkaAutomation.Budget
      |> Ash.Query.filter(scope == :person and scope_id == ^person.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    end
  end

  describe "Give access's person picker" do
    @picker ~s|[id^="search-select-"][id$="-user_id"]|
    @list ~s|[id^="search-select-"][id$="-user_id"] [data-role="gervaz-relation-list"]|

    defp picker(ctx) do
      view = open(as(ctx.admin))
      view |> element("[data-testid=people-give]") |> render_click()
      render_async(view)
      view |> element(@picker) |> render_hook("relation_focus", %{"filter" => "user_id"})
      render_async(view)
      view
    end

    defp searched(view, text) do
      view
      |> element(~s|form:has(input[name="_search_user_id"])|)
      |> render_change(%{"_search_user_id" => text, "_target" => ["_search_user_id"]})

      render_async(view)
      view |> element(@list) |> render()
    end

    test "says a search for nobody matches, and lists a person it finds", ctx do
      newcomer = create_user_with_permissions!([@workflow], site_id: ctx.site.id)
      view = picker(ctx)

      list = searched(view, "nobody-by-this-name")
      assert list =~ "No user of this site without a role matches."
      refute list =~ "has a role in Automation already"

      list = searched(view, newcomer.email |> to_string() |> String.slice(0, 6))
      assert list =~ name(newcomer)
      refute list =~ "No user of this site without a role matches."
    end

    test "says everyone has a role when nobody is left to pick", ctx do
      list = ctx |> picker() |> element(@list) |> render()

      assert list =~ "Every user of this site has a role in Automation already."
      refute list =~ "No user of this site without a role matches."
    end
  end

  defp saved(ctx, params) do
    {:ok, saved} =
      AccessForm
      |> Ash.Changeset.for_create(:save, Map.put(params, :project_id, ctx.project_id),
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create()

    Process.put(:last_saved, saved)
    saved
  end

  defp last_saved, do: Process.get(:last_saved)

  defp may_answer_on?(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("input[type=checkbox][name$='[may_answer]']")
    |> Enum.any?(&(LazyHTML.attribute(&1, "checked") != []))
  end

  defp member(ctx, person) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^person.id and project_id == ^ctx.project_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp project_member(ctx, person, project_id) do
    ProjectMember
    |> Ash.Query.filter(user_id == ^person.id and project_id == ^project_id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  # A second role of `person`, a runner in a project "Ops" of the test's site.
  defp second_role!(ctx, person, actor) do
    ops = create_project!(%{name: "Ops"}, actor: actor, tenant: ctx.site.id)

    {:ok, _saved} =
      AccessForm
      |> Ash.Changeset.for_create(
        :save,
        %{user_id: person.id, project_id: ops.id, role: :runner, may_answer: true},
        actor: actor,
        tenant: ctx.site.id
      )
      |> Ash.create()

    ops
  end

  # A publisher of the test's project who also holds the permissions `extra`.
  defp publisher!(ctx, extra) do
    user = create_user_with_permissions!([@workflow | extra], site_id: ctx.site.id)
    role!(ctx, user, :publisher, true, ctx.site)
    user
  end

  # Makes `person` the publisher of `project` and takes the admin, its first one, out.
  defp only_publisher!(ctx, person, project) do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    MishkaAutomation.change_member_role!(
      project_member(ctx, person, project.id),
      :publisher,
      opts
    )

    MishkaAutomation.remove_member!(project_member(ctx, ctx.admin, project.id), opts)
  end

  defp take_away(view, project_id) do
    view
    |> element(
      ~s([data-testid=person-role][data-project="#{project_id}"] [data-testid=person-role-remove])
    )
    |> render_click()
  end

  describe "one person" do
    test "shows their roles, the cards they have to answer and what they did", ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])

      view = open(as(ctx.admin), @path <> "/" <> runner.id)
      assert has_element?(view, "[data-testid=person-head]", name(runner))
      assert has_element?(view, "[data-testid=person-role]", "Runner")
      assert has_element?(view, "[data-testid=person-card]", "Send the newsletter")
      assert has_element?(view, "[data-testid=person-card] [phx-hook=Countdown]")
      assert has_element?(view, "[data-testid=person-extras]", "Answers the cards of 1 project")

      view |> element("[data-testid=person-tabs-made]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-made-empty]")

      view |> element("[data-testid=person-tabs-activity]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-no-acts]")
      assert has_element?(view, "[data-testid=person-act-card]", "Cards")
    end

    test "the menu's Cards to answer takes the reader to Has to answer on Overview, with no toast",
         ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])
      person_path = @path <> "/" <> runner.id

      view = open(as(ctx.admin), person_path <> "?tab=made")
      item = element(view, "[data-testid=person-their-cards][role=menuitem]")
      assert render(item) =~ "Cards to answer"

      # The press is the browser's: it patches the address to Overview with the panel's #hash,
      # which LiveView scrolls to, and focuses the panel when it is already in view.
      assert has_element?(
               view,
               ~s([data-testid=person-their-cards][phx-click*='"#{person_path}#person-cards"'])
             )

      assert has_element?(view, "[data-testid=person-their-cards][phx-click*=focus]")

      # The page's buttons draw their line as the browser does; a menu's items keep the line of
      # One workflow's menu, so both menus are as tall.
      assert has_element?(
               view,
               "[data-testid=automation-person-page][class*='[&_button:not([role=menuitem])]:leading-[normal]']"
             )

      assert has_element?(
               view,
               "[data-testid=automation-person-page][class*='[&_[role=menuitem]]:leading-[1.5]']"
             )

      assert has_element?(view, "section#person-cards[tabindex='-1'][data-testid=person-cards]")

      refute has_element?(view, "[data-testid=person-their-cards][phx-click*=their_cards]")

      render_patch(view, person_path)
      render_async(view)
      assert has_element?(view, "#person-cards [data-testid=person-card]", "Send the newsletter")
    end

    test "shows the head's skeleton until the person is read, and each part's own error with Try again",
         ctx do
      ref = watch_telemetry([Show.read_failed_event()])
      runner = person!(ctx, :runner, true)
      path = @path <> "/" <> runner.id

      {:ok, view, html} = live(as(ctx.admin), path)
      assert html =~ ~s(data-testid="person-head-loading")
      settled(view)
      assert has_element?(view, "[data-testid=person-head]", name(runner))

      rename!("mishka_automation_level_changes", "mishka_automation_level_changes_gone")
      log = capture_log(fn -> send(self(), {:view, open(as(ctx.admin), path)}) end)
      assert_received {:view, view}
      assert log =~ "The Person page could not read its person"
      assert_received {_event, ^ref, %{count: 1}, %{part: :person}}
      assert has_element?(view, "[data-testid=person-head-error]", "could not be read")
      refute has_element?(view, "[data-testid=person-head]")

      rename!("mishka_automation_level_changes_gone", "mishka_automation_level_changes")
      view |> element("[data-testid=person-head-retry]") |> render_click()
      settled(view)
      assert has_element?(view, "[data-testid=person-head]", name(runner))

      # Activity reads its entries once its tab opens.
      view |> element("[data-testid=person-tabs-activity]") |> render_click()
      render_async(view)
      rename!("mishka_automation_level_changes", "mishka_automation_level_changes_gone")

      capture_log(fn ->
        view |> element("[data-testid=person-act-change]") |> render_click()
        render_async(view)
      end)

      assert_received {_event, ^ref, %{count: 1}, %{part: :acts}}
      assert has_element?(view, "[data-testid=person-acts-error]", "could not be read")
      refute has_element?(view, "[data-testid=person-no-acts]")
      assert has_element?(view, "[data-testid=person-head]", name(runner))

      rename!("mishka_automation_level_changes_gone", "mishka_automation_level_changes")
      view |> element("[data-testid=person-acts-retry]") |> render_click()
      render_async(view)
      refute has_element?(view, "[data-testid=person-acts-error]")
      assert has_element?(view, "[data-testid=person-no-acts]")
    end

    test "follows their runs: a run they start moves their runs live", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.admin.id)
      before = runs_shown(view)

      ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
      start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)
      assert_receive {_event, ^ref, _measurements, _metadata}
      render_async(view)

      assert runs_shown(view) == before + 1
    end

    test "a run they start moves their active-now pill, last seen and runs on their page without a reload",
         ctx do
      runner = person!(ctx, :runner)
      view = open(as(ctx.admin), @path <> "/" <> runner.id)

      refute has_element?(view, "[data-testid=person-live]")
      assert [before] = texts(view, "[data-testid=person-sub]")
      assert before =~ "last seen not yet"
      assert runs_shown(view) == 0

      ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
      start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)
      assert_receive {_event, ^ref, _measurements, _metadata}
      render_async(view)

      assert has_element?(view, "[data-testid=person-live]", "active now")
      assert [after_run] = texts(view, "[data-testid=person-sub]")
      assert after_run =~ "last seen active now"
      assert runs_shown(view) == 1
    end

    test "a card's time left on their page is the browser's countdown, never ticked by the page",
         ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"])

      view = open_traced(as(ctx.admin), @path <> "/" <> runner.id)

      assert {["Countdown"], [iso]} = countdown_of(view, "[data-testid=person-card] time")
      assert {:ok, _end, 0} = DateTime.from_iso8601(iso)
      assert timers_of(view.pid) -- [:sidebar_status_tick] == []
    end

    test "the reader's own page says You, and lists what they made and did", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.admin.id)
      assert has_element?(view, "[data-testid=person-head] h1", "You")

      view |> element("[data-testid=person-tabs-made]") |> render_click()
      render_async(view)
      assert has_element?(view, "[data-testid=person-made-row]", ctx.workflow.name)
    end

    test "Workflows made, their tab and the Makers count the workflows not archived", ctx do
      writer = person!(ctx, :editor)
      scope = [actor: writer, tenant: ctx.site.id]
      kept = MishkaAutomation.create_workflow!(%{name: "Kept", project_id: ctx.project_id}, scope)
      gone = MishkaAutomation.create_workflow!(%{name: "Gone", project_id: ctx.project_id}, scope)
      made = fn -> Roster.one(ctx.site.id, writer.id).made end
      assert made.() == 2

      assert {:ok, _archived} = Scope.archive(gone, %{reason: "Done"}, ctx.admin)
      assert made.() == 1

      view = open(as(ctx.admin), @path <> "/" <> writer.id <> "?tab=made")
      assert texts(view, "[data-testid=person-stat-made] [data-role=value]") == ["1"]
      assert [tab] = texts(view, "[data-testid=person-tabs-made]")
      assert tab =~ ~r/Made by them\s+1$/
      assert has_element?(view, "[data-testid=person-made-row]", "Kept")
      refute has_element?(view, "[data-testid=person-made-row]", "Gone")

      assert has_element?(
               view,
               "[data-testid=person-made-foot]",
               "Everything they made is shown."
             )

      assert {:ok, _archived} = Scope.archive(kept, %{reason: "Done"}, ctx.admin)
      makers = open(as(ctx.admin), @path <> "?filter=makers")
      refute has_element?(makers, "[data-testid=people-row][data-person=\"#{writer.id}\"]")
    end

    test "a thousand and more of a person's numbers has its separator", ctx do
      person = %{runs: 2046, own_steps: 1310, answered: 12}

      assert Enum.map(Page.usage(person, nil, ctx.admin).tiles, & &1.value) ==
               ["2,046", "1,310", "12"]

      tile = %{key: "runs", label: "Runs started", value: 2046, note: "this month", class: nil}
      html = render_component(&Parts.person_stats/1, tiles: [tile])
      assert html =~ ~r/data-role="value">\s*2,046/
    end

    test "the notes chip counts the notes they added, live, and opens Knowledge on them", ctx do
      writer =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      path = @path <> "/" <> writer.id <> "?tab=made"
      chip = "[data-testid=person-notes]"
      shelf = Knowledge.memory!(ctx.site)
      note! = fn -> Knowledge.note!(shelf, scope: :site, actor: writer) end

      view = open(as(ctx.admin), path)
      refute has_element?(view, chip)

      HubPageCase.settled(view, note!)
      assert view |> element(chip) |> render() |> unmarked() =~ "1 note"

      note!.()
      view = open(as(ctx.admin), path)
      assert view |> element(chip) |> render() |> unmarked() =~ "2 notes"

      assert {:error, {:live_redirect, %{to: to}}} = view |> element(chip) |> render_click()
      assert to == Routes.knowledge_path(by: writer.id) <> "#notes"

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      refute has_element?(open(as(reader), path), chip)
    end

    test "Has to answer names a look's card by what its step's Guard asked for", ctx do
      runner = person!(ctx, :runner, true)
      card!(ctx, ["role:runner"], %{"review" => "error"})

      view = open(as(ctx.admin), @path <> "/" <> runner.id)
      assert has_element?(view, "[data-testid=person-card]", "Its Guard: a look when it fails")
    end

    test "a role with its cards off says so; Edit's save turns them on, Undo back off", ctx do
      quiet = person!(ctx, :runner, false)
      view = open(as(ctx.admin), @path <> "/" <> quiet.id)
      assert has_element?(view, "[data-testid=person-role] [data-role=no-cards]")

      view |> element("[data-testid=person-role-edit]") |> render_click()

      send(
        view.pid,
        {:form_saved, :create, saved(ctx, %{user_id: quiet.id, role: :runner, may_answer: true})}
      )

      render_async(view)
      refute has_element?(view, "[data-testid=person-role] [data-role=no-cards]")

      send(view.pid, {:toast_undo, {:access, last_saved()}})
      render_async(view)
      assert has_element?(view, "[data-testid=person-role] [data-role=no-cards]")
    end

    test "Remove asks why, takes the roles away, and Give the roles back returns them", ctx do
      leaver = person!(ctx, :editor, true)
      view = open(as(ctx.admin), @path <> "/" <> leaver.id)

      view |> element("[data-testid=person-remove]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "Left the team"})
      render_async(view)

      assert has_element?(view, "[data-testid=person-gone]")
      assert has_element?(view, "[data-testid=person-no-roles]")
      refute member(ctx, leaver)

      view |> element("[data-testid=person-give-back]") |> render_click()
      render_async(view)
      refute has_element?(view, "[data-testid=person-gone]")
      assert %{role: :editor, may_answer: true} = member(ctx, leaver)

      [removal] =
        Removal
        |> Ash.Query.filter(user_id == ^leaver.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert removal.reason == "Left the team"
      assert removal.given_back_at
    end

    test "Take this role away asks first, takes one role, keeps the other, and Undo gives it back",
         ctx do
      person = person!(ctx, :editor, true)
      ops = second_role!(ctx, person, ctx.admin)
      view = open(as(ctx.admin), @path <> "/" <> person.id)
      assert length(texts(view, "[data-testid=person-role-remove]")) == 2

      take_away(view, ops.id)
      assert unmarked(render(view)) =~ "out of Ops?"
      render_submit(view, "question_confirm", %{})
      render_async(view)

      refute project_member(ctx, person, ops.id)
      assert %{role: :editor} = member(ctx, person)
      assert has_element?(view, ~s([data-testid=person-role][data-project="#{ctx.project_id}"]))
      refute has_element?(view, ~s([data-testid=person-role][data-project="#{ops.id}"]))

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      render_async(view)
      assert %{role: :runner, may_answer: true} = project_member(ctx, person, ops.id)
      assert has_element?(view, ~s([data-testid=person-role][data-project="#{ops.id}"]))
    end

    test "a master on a picked site takes a role away through the master's action", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = AdminSite.keep(master, ctx.site.id)
      person = person!(ctx, :editor, true)
      ops = second_role!(ctx, person, ctx.admin)

      view = open(as(master), @path <> "/" <> person.id)
      take_away(view, ops.id)
      render_submit(view, "question_confirm", %{})
      render_async(view)

      refute project_member(ctx, person, ops.id)
      assert member(ctx, person)

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      render_async(view)
      assert project_member(ctx, person, ops.id)
    end

    test "the last role taken away keeps the person's page, saying they have none", ctx do
      person = person!(ctx, :editor, true)
      view = open(as(ctx.admin), @path <> "/" <> person.id)

      take_away(view, ctx.project_id)
      render_submit(view, "question_confirm", %{})
      render_async(view)

      refute member(ctx, person)
      assert has_element?(view, "[data-testid=person-head]")
      refute has_element?(view, "[data-testid=person-role]")
    end

    test "Remove is not offered for the owner of the site or for oneself", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      leaver = person!(ctx, :editor, true)

      refute has_element?(
               open(as(ctx.admin), @path <> "/" <> owner.id),
               "[data-testid=person-remove]"
             )

      refute has_element?(
               open(as(ctx.admin), @path <> "/" <> ctx.admin.id),
               "[data-testid=person-remove]"
             )

      assert has_element?(
               open(as(ctx.admin), @path <> "/" <> leaver.id),
               "[data-testid=person-remove]"
             )

      view = open(as(ctx.admin), @path <> "/" <> owner.id)
      render_click(view, "remove", %{})
      assert render(view) =~ Removal.owner_text()
    end

    test "Add a role starts with its cards on; a role that replaces another says so", ctx do
      holder = person!(ctx, :publisher, true)
      view = open(as(ctx.admin), @path <> "/" <> holder.id)

      view |> element("[data-testid=person-add-role]") |> render_click()
      assert may_answer_on?(view)

      send(
        view.pid,
        {:form_saved, :create, saved(ctx, %{user_id: holder.id, role: :runner, may_answer: true})}
      )

      render_async(view)

      project =
        Ash.get!(MishkaAutomation.Project, ctx.project_id, tenant: ctx.site.id, authorize?: false)

      assert unmarked(render(view)) =~
               "Changed #{name(holder)} from Publisher to Runner in #{project.name}."

      assert %{role: :runner} = member(ctx, holder)
    end

    test "a form's site is handed only when the page names one: a master on All sites picks it" do
      assert MishkaAutomation.Helpers.SiteField.handed?(%{
               defaults: %{site_id: Ash.UUID.generate()}
             })

      refute MishkaAutomation.Helpers.SiteField.handed?(%{defaults: %{site_id: nil}})
      refute MishkaAutomation.Helpers.SiteField.handed?(%{defaults: nil})
    end

    test "a role's Edit draws \"May raise a workflow up to\" with no empty choice", ctx do
      holder = person!(ctx, :publisher, true)
      view = open(as(ctx.admin), @path <> "/" <> holder.id)

      view |> element("[data-testid=person-role-edit]") |> render_click()

      choices =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("select[name$='[raise_to]'] option")
        |> Enum.map(&(&1 |> LazyHTML.attribute("value") |> List.first()))

      assert choices == ["0", "2", "3", "4"]
    end

    test "Activity's filter narrows the entries, and each opens its drawer, whose Open it goes to its page",
         ctx do
      runner = person!(ctx, :runner, true)
      run = start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)

      card =
        ctx
        |> card!(["role:runner"])
        |> Ash.Seed.update!(%{
          answered_by_id: runner.id,
          answer_kind: :approved,
          answered_at: DateTime.utc_now()
        })

      master = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = AdminSite.keep(master, ctx.site.id)

      for reader <- [ctx.admin, master] do
        view = open(as(reader), @path <> "/" <> runner.id <> "?tab=activity")
        kinds = fn -> view |> acts() |> Enum.map(&elem(&1, 0)) |> Enum.sort() end
        assert kinds.() == ["card", "run"]

        for {kind, at, page} <- [
              {"card", "card-" <> card.id,
               "/admin/dashboard/automation/decisions?card=" <> card.id},
              {"run", "run-" <> run.id, Routes.run_path(run.id)}
            ] do
          view |> element("[data-testid=person-act-#{kind}]") |> render_click()
          assert_patch(view, @path <> "/" <> runner.id <> "?act=#{kind}&tab=activity")
          render_async(view)
          assert acts(view) == [{kind, at}]

          view |> element("[data-testid=person-act-entry]") |> render_click()
          assert has_element?(view, "[data-testid=person-entry]", name(runner))
          assert has_element?(view, ~s([data-testid=person-entry-open][href="#{page}"]))
        end

        view |> element("[data-testid=person-act-change]") |> render_click()
        render_async(view)
        assert has_element?(view, "[data-testid=person-no-acts]", "Nothing of this kind")
      end
    end

    test "Activity on All sites reads every site's entries with their workflow's name", ctx do
      runner = person!(ctx, :runner, true)
      start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)

      assert %{entries: [entry]} = Page.activity(%{id: runner.id}, nil, "all", 0, ctx.admin)
      assert entry.text =~ ctx.workflow.name
    end

    test "Activity reads the same 30 days its counts do, each entry with a readable reference",
         ctx do
      runner = person!(ctx, :runner, true)
      run = start_run!(%{workflow_id: ctx.workflow.id}, actor: runner, tenant: ctx.site.id)
      person = %{id: runner.id}
      now = DateTime.utc_now()
      later = DateTime.add(now, 31, :day)

      assert %{entries: [entry]} = Page.activity(person, ctx.site.id, "all", 0, ctx.admin, now)
      assert unmarked(entry.ref) == "Run ##{run.number}"
      assert Page.activity_counts(person, ctx.site.id, now)["all"] == 1

      assert %{entries: []} = Page.activity(person, ctx.site.id, "all", 0, ctx.admin, later)
      assert Page.activity_counts(person, ctx.site.id, later)["all"] == 0
    end
  end

  describe "who holds all of Automation, and who may open it" do
    defp permissions(user) do
      user.id
      |> MishkaAutomation.People.CmsAccess.user()
      |> Map.fetch!(:permissions)
      |> Enum.map(& &1.name)
    end

    defp granter!(ctx),
      do:
        create_user_with_permissions!(
          ["admin:dashboard:automation:*", "admin:dashboard:permission"],
          site_id: ctx.site.id
        )

    defp give!(ctx, user, actor, role \\ :runner) do
      AccessForm
      |> Ash.Changeset.for_create(
        :save,
        %{user_id: user.id, project_id: ctx.project_id, role: role, may_answer: true},
        actor: actor,
        tenant: ctx.site.id
      )
      |> Ash.create!()
    end

    test "Give access also gives the permission that opens Automation, and Undo takes it back",
         ctx do
      named_permission!(@workflow)
      granter = granter!(ctx)
      newcomer = create_user_with_permissions!([], site_id: ctx.site.id)

      saved = give!(ctx, newcomer, granter)
      assert saved.opened_permission_id
      assert @workflow in permissions(newcomer)

      rows = granter |> as() |> open() |> texts("[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(newcomer) and &1 =~ "Runner"))

      assert :ok = AccessForm.undo(saved, granter)
      refute @workflow in permissions(newcomer)
      refute member(ctx, newcomer)
    end

    test "a role given by a reader who may not change permissions says it cannot open yet",
         ctx do
      newcomer = create_user_with_permissions!([], site_id: ctx.site.id)

      saved = give!(ctx, newcomer, ctx.admin)
      refute saved.opened_permission_id
      refute @workflow in permissions(newcomer)

      view = open(as(ctx.admin))
      rows = texts(view, "[data-testid=people-row]")
      assert Enum.any?(rows, &(&1 =~ name(newcomer) and &1 =~ "cannot open Automation yet"))
    end

    test "the row of a holder of all of Automation says which permission; Edit takes it, Undo gives it back",
         ctx do
      granter = granter!(ctx)

      holder =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      [%{id: held}] =
        holder.id |> MishkaAutomation.People.CmsAccess.user() |> People.Roster.all_parts()

      view = open(as(granter), @path <> "/" <> holder.id)

      assert has_element?(
               view,
               ~s([data-testid=person-roles] [title="admin:dashboard:automation:*"]),
               "Every part of Automation"
             )

      refute has_element?(view, "[data-testid=person-full-edit][disabled]")

      view |> element("[data-testid=person-full-edit]") |> render_click()
      assert has_element?(view, "[data-testid=person-full]")
      view |> element("[data-testid=person-full-take]") |> render_click()
      render_async(view)

      refute "admin:dashboard:automation:*" in permissions(holder)
      assert has_element?(view, "#person-access-window")

      send(view.pid, {:toast_undo, {:full_back, holder.id, [held]}})
      render_async(view)
      assert "admin:dashboard:automation:*" in permissions(holder)
    end

    test "Edit of a holder is turned off, with why, for a reader who may not change permissions",
         ctx do
      holder =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      view = open(as(ctx.admin), @path <> "/" <> holder.id)
      assert has_element?(view, "[data-testid=person-full-edit][disabled]")
      assert has_element?(view, "[data-testid=person-full-why]")

      render_click(view, "full_access", %{})
      assert render(view) =~ "needs the permission area of the CMS"
      assert "admin:dashboard:automation:*" in permissions(holder)
    end

    test "a full admin of the site in the CMS links to its Users page for who may open it; a master has no Edit",
         ctx do
      cms_admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      view = open(as(granter!(ctx)), @path <> "/" <> cms_admin.id)
      refute has_element?(view, "[data-testid=person-full-users]")
      assert has_element?(view, "[data-testid=person-full-cms]", "somebody who manages its users")

      view = open(as(cms_admin), @path <> "/" <> cms_admin.id)
      assert has_element?(view, "[data-testid=person-full-users]")
      refute has_element?(view, "[data-testid=person-full-edit]")

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(as(master), @path <> "/" <> master.id)
      refute has_element?(view, "[data-testid=person-full-edit]")
      refute has_element?(view, "[data-testid=person-add-role]")
    end

    test "the full admin row says it in business words, the permission in a hint, and its button never wraps",
         ctx do
      cms_admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
      view = open(as(cms_admin), @path <> "/" <> cms_admin.id)

      assert has_element?(
               view,
               "[data-testid=person-role]",
               "Full admin of the site: every part of Automation. Changed in the CMS Users page."
             )

      assert has_element?(
               view,
               ~s([data-testid=person-role] [title="admin:dashboard:*"]),
               "Full admin of the site"
             )

      refute view |> texts("[data-testid=person-roles]") |> hd() =~ "admin:"
      assert has_element?(view, "[data-testid=person-full-users].whitespace-nowrap")

      assert has_element?(
               view,
               ~s([data-testid=person-sub][title="admin:dashboard:*"]),
               "Full admin of the site"
             )

      rows = granter!(ctx) |> as() |> open() |> texts("[data-testid=people-row] [data-role=role]")
      assert Enum.any?(rows, &(&1 == "Full admin of the site"))
      refute Enum.any?(rows, &(&1 =~ "in the CMS ·"))
    end

    test "a master's roles on many sites name each one's site, and Edit opens the role on its site",
         ctx do
      other = create_site!(name: "second-shop")

      %{project: other_project, workflow: other_workflow} =
        live_workflow(%{"type" => "manual"}, site: other)

      master = create_user_with_permissions!(["admin:dashboard:*"])

      {:ok, _run} =
        MishkaAutomation.Scope.create(
          MishkaAutomation.Run,
          :start,
          %{workflow_id: other_workflow.id},
          master,
          other.id
        )

      for {project_id, site} <- [{ctx.project_id, ctx.site}, {other_project.id, other}] do
        Ash.Seed.seed!(
          MishkaAutomation.ProjectMember,
          %{site_id: site.id, project_id: project_id, user_id: master.id, role: :publisher},
          tenant: site.id
        )
      end

      view = open(ctx.conn, @path <> "/" <> master.id)
      sites = texts(view, "[data-testid=person-role] [data-role=site]")
      assert Enum.sort(sites) == Enum.sort([ctx.site.name, other.name])

      view
      |> element(
        "[data-testid=person-role][data-project='#{other_project.id}'] [data-testid=person-role-edit]"
      )
      |> render_click()

      assert has_element?(view, "#person-access-window", "Role of")
      assert render(view) =~ other_project.name
    end

    test "Add a role is not offered on the reader's own page", ctx do
      view = open(as(ctx.admin), @path <> "/" <> ctx.admin.id)
      refute has_element?(view, "[data-testid=person-add-role]")
      assert render_click(view, "add_role", %{}) =~ "You cannot give yourself a role."
    end

    test "Give access is not offered to a reader who may not give roles", ctx do
      runner = person!(ctx, :runner, true)
      view = open(as(runner))
      refute has_element?(view, "[data-testid=people-give]")
      assert render_click(view, "give", %{}) =~ "You may not give a role here."
    end

    test "a publisher is offered a role only with the permission for projects, in their own projects",
         ctx do
      publisher = publisher!(ctx, [])
      someone = person!(ctx, :runner, true)
      ops = second_role!(ctx, someone, ctx.admin)
      path = @path <> "/" <> someone.id
      edit = &~s([data-testid=person-role][data-project="#{&1}"] [data-testid=person-role-edit])

      refute has_element?(open(as(publisher)), "[data-testid=people-give]")
      view = open(as(publisher), path)
      assert has_element?(view, "[data-testid=person-role]")

      for offer <- ~w(person-add-role person-role-edit person-role-remove person-remove),
          do: refute(has_element?(view, "[data-testid=#{offer}]"))

      publisher = publisher!(ctx, ["admin:dashboard:automation:project"])

      assert has_element?(open(as(publisher)), "[data-testid=people-give]")
      view = open(as(publisher), path)
      assert has_element?(view, "[data-testid=person-add-role]")
      assert has_element?(view, edit.(ctx.project_id))
      refute has_element?(view, edit.(ops.id))

      # Removal is a full admin's alone, and so is giving the roles back.
      refute has_element?(view, "[data-testid=person-remove]")
    end

    test "Give the roles back is offered only to who may take a person out", ctx do
      publisher = publisher!(ctx, ["admin:dashboard:automation:project"])
      leaver = person!(ctx, :runner, true)

      Scope.create(
        Removal,
        :remove,
        %{user_id: leaver.id, reason: "Left"},
        ctx.admin,
        ctx.site.id
      )

      for {reader, offered?} <- [{publisher, false}, {ctx.admin, true}] do
        view = open(as(reader), @path <> "/" <> leaver.id)
        assert has_element?(view, "[data-testid=person-gone]")
        assert has_element?(view, "[data-testid=person-give-back]") == offered?
      end
    end

    test "taking the only publisher of a project out says what it means, by a role and by Remove",
         ctx do
      person = person!(ctx, :editor, true)
      lonely = second_role!(ctx, person, ctx.admin)
      said = &(&1 |> render() |> unmarked() =~ "They are the only publisher of Ops")

      view = open(as(ctx.admin), @path <> "/" <> person.id)
      take_away(view, lonely.id)
      refute said.(view)

      only_publisher!(ctx, person, lonely)
      view = open(as(ctx.admin), @path <> "/" <> person.id)
      take_away(view, lonely.id)
      assert said.(view)

      view = open(as(ctx.admin), @path <> "/" <> person.id)
      view |> element("[data-testid=person-remove]") |> render_click()
      assert said.(view)
    end

    test "a master acting in a picked site gives roles and removes people there", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = AdminSite.keep(master, ctx.site.id)
      leaver = person!(ctx, :editor, true)

      view = open(as(master), @path <> "/" <> leaver.id)
      assert has_element?(view, "[data-testid=person-add-role]")
      assert has_element?(view, "[data-testid=person-change-budget][href*='person=#{leaver.id}']")
      assert has_element?(view, "[data-testid=person-remove]")

      view |> element("[data-testid=person-remove]") |> render_click()
      render_submit(view, "question_confirm", %{"reason" => "Left"})
      render_async(view)
      refute member(ctx, leaver)
    end

    test "May answer is asked only for a role that answers cards", ctx do
      viewer = %{defaults: %{site_id: ctx.site.id}, field_values: %{role: "viewer"}}
      runner = %{defaults: %{site_id: ctx.site.id}, field_values: %{role: "runner"}}

      refute AccessForm.offers_answer?(viewer)
      assert AccessForm.offers_answer?(runner)

      quiet = person!(ctx, :viewer, true)
      refute member(ctx, quiet).may_answer
    end

    test "the Undo of a person's only role goes back to People with a note", ctx do
      granter = granter!(ctx)
      newcomer = create_user_with_permissions!([], site_id: ctx.site.id)
      saved = give!(ctx, newcomer, granter)

      view = open(as(granter), @path <> "/" <> newcomer.id)
      assert has_element?(view, "[data-testid=person-head]", name(newcomer))

      send(view.pid, {:toast_undo, {:access, saved}})
      assert_redirect(view, @path)
    end

    test "a CMS permission taken on the Users page moves the person's page live", ctx do
      granter = granter!(ctx)

      holder =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      give!(ctx, holder, granter)

      view = open(as(granter), @path <> "/" <> holder.id)
      assert has_element?(view, "[data-testid=person-full-edit]")

      ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
      user = MishkaAutomation.People.CmsAccess.user(holder.id)
      {:ok, _ids} = MishkaAutomation.People.CmsAccess.take_all(user, granter)
      assert_receive {_event, ^ref, _measurements, _metadata}
      render_async(view)

      refute has_element?(view, "[data-testid=person-full-edit]")
      assert has_element?(view, "[data-testid=person-role]", "Runner")
    end
  end

  describe "the cards and their counts" do
    test "two pages of a site cost one computation of the numbers a change, and both show it",
         ctx do
      event = MishkaAutomation.People.Tiles.event()
      watch_telemetry([event])
      one = open(as(ctx.admin))
      two = open(as(ctx.admin))
      site_id = ctx.site.id

      card!(ctx, ["role:runner"])
      assert_receive {^event, _ref, %{}, %{site_id: ^site_id}}

      for view <- [one, two],
          do:
            assert(has_element?(view, "[data-testid=people-stat-waiting] [data-role=value]", "1"))

      refute_received {^event, _ref, _measurements, %{site_id: ^site_id}}
    end

    test "the list foot says how many match of how many people", ctx do
      approver = person!(ctx, :runner, true)
      _viewer = person!(ctx, :viewer)

      view = open(as(ctx.admin), @path <> "?filter=approvers")
      assert has_element?(view, "[data-testid=people-row]", name(approver))
      assert has_element?(view, "[data-testid=people-foot]", "match")
    end

    test "words find who holds all of Automation, and a project keeps them", ctx do
      holder =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      runner = person!(ctx, :runner, true)

      rows =
        ctx.admin |> as() |> open(@path <> "?q=full+access") |> texts("[data-testid=people-row]")

      assert Enum.any?(rows, &(&1 =~ name(holder)))
      refute Enum.any?(rows, &(&1 =~ name(runner)))

      rows =
        ctx.admin
        |> as()
        |> open(@path <> "?project=" <> ctx.project_id)
        |> texts("[data-testid=people-row]")

      assert Enum.any?(rows, &(&1 =~ name(holder)))
      assert Enum.any?(rows, &(&1 =~ name(runner)))
    end

    test "words of a name find a person in any order, a name only its address says too", ctx do
      unique = System.unique_integer([:positive])
      role = ["admin:dashboard:automation:workflow"]

      derived =
        create_user_with_permissions!(role,
          site_id: ctx.site.id,
          email: "quinn-site_admin.#{unique}@example.com"
        )

      named = create_user_with_permissions!(role, site_id: ctx.site.id)
      named = Ash.Seed.update!(named, %{name: "Lena Marie Fischer #{unique}"})
      other = person!(ctx, :runner, true)

      for {typed, person} <- [
            {"quinn site", derived},
            {"Admin Quinn", derived},
            {"lena fischer", named},
            {"fischer lena #{unique}", named}
          ] do
        rows =
          ctx.admin
          |> as()
          |> open(@path <> "?" <> URI.encode_query(q: typed))
          |> texts("[data-testid=people-row]")

        assert [row] = rows
        assert row =~ People.display(person)
        refute row =~ name(other)
      end
    end

    test "a viewer's may answer counts nobody as an approver", ctx do
      viewer = person!(ctx, :viewer)
      card!(ctx, ["role:viewer"])

      rows = ctx.admin |> as() |> open() |> texts("[data-testid=people-row]")
      refute Enum.any?(rows, &(&1 =~ name(viewer) and &1 =~ "1 waiting"))
    end
  end

  describe "a person's usual answer time" do
    @doc false
    def rows(_event, _measurements, %{source: "mishka_automation_waits", result: result}, test)
        when test == self(),
        do: send(test, {:wait_rows, rows_of(result)})

    def rows(_event, _measurements, _metadata, _test), do: :ok

    defp rows_of({:ok, %{num_rows: rows}}), do: rows
    defp rows_of(_error), do: nil

    defp rows_read(fun) do
      repo = Application.fetch_env!(:mishka_cms_core, :repo)
      handler = "people-wait-rows-#{inspect(self())}"
      event = repo.config()[:telemetry_prefix] ++ [:query]
      :ok = :telemetry.attach(handler, event, &__MODULE__.rows/4, self())
      result = fun.()
      :telemetry.detach(handler)
      {result, received_rows([])}
    end

    defp received_rows(rows) do
      receive do
        {:wait_rows, read} -> received_rows([read | rows])
      after
        0 -> Enum.reverse(rows)
      end
    end

    defp answered!(ctx, seconds) do
      ctx
      |> card!(["user:" <> ctx.admin.id])
      |> Ash.Seed.update!(%{
        answered_by_id: ctx.admin.id,
        answered_at: DateTime.utc_now(),
        waited_seconds: seconds
      })
    end

    test "is the median of the last 30 days, read by the database in one row", ctx do
      assert {nil, [1]} = rows_read(fn -> Page.answer_time(ctx.admin, ctx.site.id) end)

      for seconds <- [600, 30, 120, 60], do: answered!(ctx, seconds)

      assert {90, [1]} = rows_read(fn -> Page.answer_time(ctx.admin, ctx.site.id) end)

      answered!(ctx, 45)
      assert Page.answer_time(ctx.admin, ctx.site.id) == 60
      assert Page.answer_time(ctx.admin, nil) == 60
    end
  end
end
