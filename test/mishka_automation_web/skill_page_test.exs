# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SkillPageTest do
  @moduledoc """
  One skill (#65): New skill in the Library makes one and opens its page; its draft is written,
  made live and discarded there, an older version comes back as a copy; it is turned off and on
  and removed once no step names it; its uses and the steps that name it are read in few queries
  and follow a change made in another tab. A plugin's skill is read only and names its package. A
  site admin opens their site's and the global ones only, a master their picked site's, and on All
  sites a site's through `?site=`.
  """
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{Skill, Skills}
  alias MishkaAutomation.Skills.Page
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  setup :serve_localhost!
  setup :automation_site

  setup %{site: site, admin: admin} do
    master = create_user_with_permissions!(["*"])

    %{
      opts: [actor: admin, tenant: site.id],
      conn: log_in(build_conn_for_host(), admin),
      master: master,
      master_conn: log_in(build_conn_for_host(), master)
    }
  end

  defp md(slug, rules \\ "Write short sentences."),
    do: "---\nname: #{slug}\ndescription: When #{slug} applies.\n---\n#{rules}"

  defp skill!(ctx, slug \\ "house-style", opts \\ nil) do
    MishkaAutomation.create_skill!(
      %{title: "House style", files: [%{path: "SKILL.md", text: md(slug)}]},
      opts || ctx.opts
    )
  end

  defp live!(ctx, skill, number \\ 1),
    do: MishkaAutomation.skill_go_live!(skill, number, %{unchecked: true}, ctx.opts)

  defp global!(ctx, slug) do
    skill =
      Skill
      |> Ash.Changeset.for_create(
        :master_create,
        %{title: "Tone", files: [%{path: "SKILL.md", text: md(slug)}]},
        actor: ctx.master
      )
      |> Ash.create!()

    skill
    |> Ash.Changeset.for_update(:master_go_live, %{number: 1, unchecked: true}, actor: ctx.master)
    |> Ash.update!()
  end

  defp workflow!(ctx, name, slug \\ "house-style", opts \\ nil, project_id \\ nil) do
    step = %{
      "id" => "write",
      "type" => "ai.generate",
      "name" => "Write the post",
      "group" => "write",
      "settings" => %{"prompt" => "Write.", "skills" => [slug]}
    }

    create_workflow!(
      %{
        project_id: project_id || ctx.project.id,
        draft: %{
          "meta" => %{"name" => name},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "write", "name" => "Write"}],
          "steps" => [step],
          "pipes" => []
        }
      },
      opts || ctx.opts
    )
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp page(conn, tab \\ nil, slug \\ "house-style", site_id \\ nil),
    do: open(conn, Routes.skill_path(slug, tab, site_id))

  defp words(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> unmarked()

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp confirm(view, params \\ %{}) do
    render_submit(view, "question_confirm", params)
    render_async(view)
  end

  defp versions(ctx, slug \\ "house-style") do
    {:ok, skill} = Page.read(slug, ctx.admin)
    for version <- Page.versions(skill, ctx.admin), do: {version.number, version.state}
  end

  describe "New skill" do
    test "is written in the Library and opens as a draft on its own page", ctx do
      view = open(ctx.conn, Routes.library_path())
      press(view, "library-new-skill")

      typed = %{
        "title" => "House voice",
        "slug" => "house-voice",
        "applies" => ~s(A reply: "hello" too.),
        "category" => "support",
        "md" => "Be kind.\r\nRead examples/good.md."
      }

      form = "#library-skill-0-form"

      assert view
             |> form(form)
             |> render_submit(%{"form" => %{typed | "slug" => "House Voice"}})
             |> unmarked() =~ "Small letters, digits"

      view |> element("#{form} [phx-click=add_nested][phx-value-field=files]") |> render_click()

      view
      |> form(form)
      |> render_submit(%{
        "form" =>
          Map.put(typed, "files", %{"0" => %{"path" => "examples/good.md", "text" => "Hi."}})
      })

      assert_redirect(view, Routes.skill_path("house-voice", "versions"))

      {:ok, skill} = Page.read("house-voice", ctx.admin)

      assert %{summary: ~s(A reply: "hello" too.), category: "support", draft: 1, live: nil} =
               skill

      assert [%{path: "SKILL.md", text: text}, %{path: "examples/good.md", loads: :asked}] =
               Page.files(skill, ctx.admin)

      assert text =~ "Be kind.\nRead examples/good.md."
    end

    defp ask(view, form, event, params) do
      view
      |> element("#search-select-#{form}-category")
      |> render_hook(event, Map.put(params, "field", "category"))
    end

    defp search(view, form, text),
      do: view |> ask(form, "relation_search", %{"value" => text}) |> unmarked()

    test "its category is searched, and a typed name is added with the skill", ctx do
      MishkaAutomation.add_skill_category!("Customer care", ctx.opts)
      view = open(ctx.conn, Routes.library_path())
      press(view, "library-new-skill")
      form = "library-skill-0"

      assert view |> element("#search-select-#{form}-category") |> render() |> unmarked() =~
               "Writing"

      care = search(view, form, "care")
      assert care =~ "Customer care" and care =~ ~s(Add &quot;care&quot;)
      same = search(view, form, "customerCARE")
      assert same =~ "Customer care"
      refute same =~ ~s(Add &quot;)
      assert search(view, form, "Marketing") =~ ~s(Add &quot;Marketing&quot;)

      ask(view, form, "relation_select", %{
        "id" => "new:Marketing",
        "label" => "Add \"Marketing\""
      })

      names = fn ->
        ctx.site.id |> Skills.Categories.list() |> Enum.map(& &1.name) |> Enum.drop(3)
      end

      assert names.() == ["Customer care"]

      view
      |> form("##{form}-form")
      |> render_submit(%{
        "form" => %{
          "title" => "Launch",
          "slug" => "launch",
          "applies" => "A launch.",
          "md" => "Be kind."
        }
      })

      assert_redirect(view, Routes.skill_path("launch", "versions"))
      assert names.() == ["Customer care", "Marketing"]
      assert {:ok, %{category_name: "Marketing"} = skill} = Page.read("launch", ctx.admin)

      view = page(ctx.conn, nil, "launch")
      press(view, "skill-write")
      form = "skill-version-1"
      ask(view, form, "relation_select", %{"id" => "new:Campaigns", "label" => "Campaigns"})

      view
      |> form("##{form}-form")
      |> render_submit(%{"form" => %{"note" => "Moved"}})

      assert view |> settled() |> render() |> unmarked() =~ "Campaigns"
      assert Ash.get!(Skill, skill.row.id, authorize?: false).category != skill.category
    end

    test "a master on All sites picks its site, or keeps it for every site", ctx do
      for {slug, site_id} <- [{"for-all", nil}, {"for-one", ctx.site.id}] do
        view = open(ctx.master_conn, Routes.library_path())
        press(view, "library-new-skill")

        if site_id do
          view
          |> element("#search-select-library-skill-0-site_id")
          |> render_hook("relation_select", %{
            "field" => "site_id",
            "id" => site_id,
            "label" => ctx.site.name
          })
        end

        view
        |> form("#library-skill-0-form")
        |> render_submit(%{
          "form" => %{"title" => slug, "slug" => slug, "applies" => "Any.", "md" => "Be kind."}
        })

        assert_redirect(view, Routes.skill_path(slug, "versions", site_id))
        assert %{site_id: ^site_id} = Ash.get!(Skill, [slug: slug], authorize?: false)
      end
    end
  end

  describe "its versions" do
    test "a draft is written, made live after asking, and an older one comes back as a copy",
         ctx do
      live!(ctx, skill!(ctx))
      view = page(ctx.conn)
      assert words(view, "skill-state") =~ "In use"

      press(view, "skill-write")
      form = "#skill-version-1-form"
      assert view |> element(form) |> render() =~ "Write short sentences."

      assert view
             |> form(form)
             |> render_submit(%{"form" => %{"md" => "No front matter", "note" => "Longer"}})
             |> unmarked() =~ "SKILL.md"

      view
      |> form(form)
      |> render_submit(%{
        "form" => %{"md" => md("house-style", "Write long sentences."), "note" => "Longer"}
      })

      assert_patch(view, Routes.skill_path("house-style", "versions"))
      render_async(view)
      assert versions(ctx) == [{2, :draft}, {1, :live}]
      assert words(view, "skill-versions") =~ "Longer"

      press(view, "skill-version-go-live")
      render_async(view)
      assert view |> render() |> unmarked() =~ "No example uses this skill yet"
      press(view, "skill-live-go")
      render_async(view)
      assert versions(ctx) == [{2, :live}, {1, :replaced}]

      view |> element("[data-testid=skill-version-compare]") |> render_click()
      assert words(view, "skill-compare") =~ "Write long sentences."
      assert has_element?(view, "[data-testid=skill-compare] [data-mark=del]", "short")

      for number <- [1, 2],
          do:
            assert(
              has_element?(
                view,
                "[data-testid=skill-compare-evals][data-number='#{number}']",
                "none were asked"
              )
            )

      press(view, "skill-version-go-back")
      confirm(view, %{"reason" => "Too long"})
      assert versions(ctx) == [{3, :live}, {2, :replaced}, {1, :replaced}]
      assert words(view, "skill-versions") =~ "a copy of version 1"
    end

    test "a draft is discarded; one opened before another was saved keeps what was written",
         ctx do
      skill = live!(ctx, skill!(ctx))
      view = page(ctx.conn, "versions")
      press(view, "skill-write")

      MishkaAutomation.new_skill_version!(
        skill,
        %{files: [%{path: "SKILL.md", text: md("house-style", "From the other tab.")}]},
        ctx.opts
      )

      refused =
        view
        |> form("#skill-version-1-form")
        |> render_submit(%{"form" => %{"md" => md("house-style", "Mine."), "note" => "Mine"}})
        |> unmarked()

      assert refused =~ "Version 2 was saved since you opened this"
      assert refused =~ "Mine."

      render_async(view)
      press(view, "skill-version-discard")
      confirm(view)
      assert versions(ctx) == [{1, :live}]
    end

    test "twenty are read at a time", ctx do
      skill = live!(ctx, skill!(ctx))
      files = [%{path: "SKILL.md", text: md("house-style", "Again.")}]
      live!(ctx, MishkaAutomation.new_skill_version!(skill, %{files: files}, ctx.opts), 2)

      for number <- 1..20 do
        Skill
        |> Ash.get!([slug: "house-style"], ctx.opts)
        |> MishkaAutomation.skill_go_back!(number, "Again", ctx.opts)
      end

      view = page(ctx.conn, "versions")
      count = fn -> view |> render() |> rows("skill-version") end
      assert count.() == Page.per()
      press(view, "skill-versions-more")
      render_async(view)
      assert count.() == 22
    end
  end

  describe "on and off" do
    test "turning it off asks why, says so on the page, and Undo turns it on", ctx do
      live!(ctx, skill!(ctx))
      workflow!(ctx, "Blog desk")
      view = page(ctx.conn)

      press(view, "skill-turn-off")
      assert view |> render() |> unmarked() =~ "1 workflow names it"
      confirm(view, %{"reason" => "Out of date"})

      assert words(view, "skill-off-why") =~ "Out of date"
      render_async(view)
      assert words(view, "skill-stat-loaded") =~ "0%"
      assert words(view, "skill-lately-empty") =~ "It is off"
      refute has_element?(view, "[data-testid=skill-use]")
      assert words(page(ctx.conn, "used"), "skill-used-row") =~ "none, it is off"
      assert {:ok, [%{off?: true}]} = Skills.live(ctx.site.id, ["house-style"])

      library = open(ctx.conn, Routes.library_path())
      assert has_element?(library, "[data-skill=house-style] [data-testid=library-skill-off]")

      press(view, "skill-band-on")
      render_async(view)
      refute has_element?(view, "[data-testid=skill-off]")
      assert {:ok, [%{off?: false}]} = Skills.live(ctx.site.id, ["house-style"])
    end

    test "one that nothing names says that an AI step or a Coding agent can name it", ctx do
      skill!(ctx)
      view = page(ctx.conn, "used")

      assert words(view, "skill-stat-used") =~ "name it in an AI step or a Coding agent"
      assert words(view, "skill-used-empty") =~ "Add it to an AI step or a Coding agent"
    end

    test "one a step names is not removed and lists where; one nothing names is", ctx do
      live!(ctx, skill!(ctx))
      workflow = workflow!(ctx, "Blog desk")
      view = page(ctx.conn)

      press(view, "skill-remove")
      assert_patch(view, Routes.skill_path("house-style", "used"))
      render_async(view)
      assert words(view, "skill-used-row") =~ "Blog desk"
      refute words(view, "skill-used-row") =~ "false"
      assert {:ok, _still_here} = Page.read("house-style", ctx.admin)

      ref = watch_telemetry([LivePage.settled_event()])
      MishkaAutomation.archive_workflow!(workflow, ctx.opts)
      assert_receive {[:mishka_cms, _, _], ^ref, _, _}
      render_async(view)

      press(view, "skill-remove")
      render_submit(view, "question_confirm", %{})
      assert_redirect(view, Routes.library_path() <> "#skills")
      assert :none = Page.read("house-style", ctx.admin)
    end
  end

  test "the projects it is kept for are told apart", ctx do
    general = create_project!(%{name: "General"}, ctx.opts)
    ids = [general.id, twin_project!(general, ctx.opts).id]
    files = [%{path: "SKILL.md", text: md("house-style")}]

    MishkaAutomation.create_skill!(
      %{title: "House style", files: files, who: :projects, project_ids: ids},
      ctx.opts
    )

    assert {:ok, %{kept: %{names: names}}} = Page.read("house-style", ctx.admin)
    assert Enum.sort(names) == ["General", "General (2)"]
  end

  describe "how much it is used" do
    test "its numbers, latest uses and steps are read in few queries, however many there are",
         ctx do
      live!(ctx, skill!(ctx))
      for n <- 1..3, do: workflow!(ctx, "Desk #{n}")

      assert {{:ok, skill}, [_one]} = queries(fn -> Page.read("house-style", ctx.admin) end)

      {counts, tables} = queries(fn -> Page.counts(skill, ctx.admin) end)
      assert %{workflows: 3, runs: 0} = counts
      assert length(tables) in 2..3

      {used, tables} = queries(fn -> Page.used_by(skill, ctx.admin) end)

      assert %{count: 3, steps: [%{step: "Write the post", draft_only?: true, share: nil} | _]} =
               used

      assert length(tables) in 2..4

      assert {[], [_one]} = queries(fn -> Page.lately(skill, ctx.admin) end)
    end

    test "another tab follows a change, and never one of another site's skill", ctx do
      skill = live!(ctx, skill!(ctx))
      view = page(ctx.conn, "versions")
      ref = watch_telemetry([LivePage.settled_event()])

      other = create_site!()
      theirs = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      skill!(ctx, "their-style", actor: theirs, tenant: other.id)
      render(view)
      refute_received {_settled, ^ref, _, _}

      MishkaAutomation.turn_skill_off!(skill, "From the other tab", ctx.opts)
      assert_receive {_settled, ^ref, _, _}
      render_async(view)
      assert words(view, "skill-off-why") =~ "From the other tab"
    end
  end

  describe "whose it is" do
    test "a site admin never opens another site's; the page says it is not here", ctx do
      other = create_site!()
      theirs = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
      skill!(ctx, "their-style", actor: theirs, tenant: other.id)

      for path <- [
            Routes.skill_path("their-style"),
            Routes.skill_path("their-style", nil, other.id)
          ] do
        {:ok, view, html} = live(ctx.conn, path)
        assert has_element?(view, "[data-testid=skill-not-here]")
        refute html =~ other.name
      end
    end

    test "a global skill is read only on a site, and a master changes it on All sites", ctx do
      global!(ctx, "tone")
      view = page(ctx.conn, nil, "tone")
      assert has_element?(view, "[data-testid=skill-global]")
      refute has_element?(view, "[data-testid=skill-write]")

      size = MishkaAutomation.Skills.tokens(md("tone"))
      assert {:ok, %{files: 1, tokens: ^size, call_tokens: ^size}} = Page.read("tone", ctx.admin)

      render_click(view, "do_off", %{"reason" => "Mine now"})
      assert {:ok, %{off: nil}} = Page.read("tone", ctx.admin)

      view = page(ctx.master_conn, nil, "tone")
      press(view, "skill-turn-off")
      confirm(view, %{"reason" => "Out of date"})
      assert {:ok, %{off: %{why: "Out of date"}}} = Page.read("tone", ctx.admin)

      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      refute ctx.master_conn |> page(nil, "tone") |> has_element?("[data-testid=skill-write]")
    end

    test "a master on All sites is asked whose when two sites have it, then changes it as that site's admin",
         ctx do
      live!(ctx, skill!(ctx))
      other = create_site!()
      theirs = create_user_with_permissions!(["*"], site_id: other.id)
      skill!(ctx, "house-style", actor: theirs, tenant: other.id)
      {:ok, view, _html} = live(ctx.master_conn, Routes.skill_path("house-style"))
      assert words(view, "skill-which-site") =~ ctx.site.name

      path = Routes.skill_path("house-style", nil, ctx.site.id)
      assert has_element?(view, ~s([data-testid=skill-site][href="#{path}"]))

      view = page(ctx.master_conn, nil, "house-style", ctx.site.id)

      # A long word of "Applies when" breaks inside the head.
      assert has_element?(
               view,
               ~s([data-testid=skill-head-when][class*="overflow-wrap:anywhere"])
             )

      assert words(view, "skill-site-name") =~ ctx.site.name
      press(view, "skill-turn-off")
      confirm(view, %{"reason" => "Out of date"})
      assert {:ok, %{off: %{why: "Out of date"}}} = Page.read("house-style", ctx.admin)
    end

    test "a plugin's skill is read only and names the package that brings it", ctx do
      view = page(ctx.conn, "files", "writing-a-blog-post")

      assert words(view, "skill-plugin") =~ "The plugin Automation brings this skill"
      refute has_element?(view, "[data-testid=skill-write]")
      plugin = open(ctx.conn, Routes.plugin_path("mishka_automation"))
      refute has_element?(plugin, "[data-testid=not-here]")

      view |> element("[data-testid=skill-file]") |> render_click()
      assert words(view, "skill-file-open") =~ "writing-a-blog-post"
    end

    test "who reads the Library without its area sees no button that changes a skill", ctx do
      live!(ctx, skill!(ctx))
      conn = narrow_conn(ctx.site, ["admin:dashboard:automation:workflow"])
      refute conn |> page() |> has_element?("[data-testid=skill-write]")

      refute conn
             |> open(Routes.library_path())
             |> has_element?("[data-testid=library-new-skill]")
    end
  end

  defp rows(html, testid),
    do:
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=#{testid}]")
      |> Enum.count()
end
