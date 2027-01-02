# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ChecksEverySiteTest do
  @moduledoc """
  Checks and learning (#420) with two sites that both have packs, findings, lessons, prompts and a judge: a
  master on All sites sees every site's with its site and acts on the site of the row, one on another site
  opens a record by its address, and a site admin finds nothing of the other, by address or by event.
  """
  # A page test serves `localhost`, which the node caches.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [memory!: 1]
  import MishkaAutomation.Test.Memory, only: [queries_anywhere: 1]

  alias MishkaAutomation.{CheckPack, Finding, KnowledgeNote, Scope}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Learning.Week
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @bare ~s(<img src="/mug.webp">)
  @everything ~w(admin:dashboard:automation:* admin:dashboard:automation:knowledge:share)

  setup ctx do
    %{one: stocked!(ctx.site, "Shop"), two: stocked!(create_site!(), "Blog")}
  end

  # A site with a workflow that left a finding, one with a prompt, a lesson that waits and a pack of its own.
  defp stocked!(site, name) do
    admin = create_user_with_permissions!(@everything, site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: name}, opts)

    checked = %{
      "type" => "data.transform",
      "settings" => %{"set" => %{"text" => @bare}},
      "checks" => [Packs.ref("content", "light")]
    }

    checked = workflow!(project, name <> " news", checked, opts)
    start_run!(%{workflow_id: checked.id}, opts)
    drain()

    asks = %{"type" => "ai.generate", "settings" => %{"prompt" => "Write it."}}
    asks = workflow!(project, name <> " post", asks, opts)
    {:ok, pack} = Scope.create(CheckPack, :make, %{name: name <> " rules"}, admin, site.id)

    %{
      site: site,
      admin: admin,
      opts: opts,
      pack: pack,
      prompt: asks.id <> ":write",
      lesson: lesson!(site, asks, name <> " quotes only its page."),
      finding: Ash.read_one!(Finding, opts)
    }
  end

  defp workflow!(project, name, step, opts) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "desk", "name" => "Desk"}],
      "steps" => [Map.merge(%{"id" => "write", "group" => "desk", "name" => "Write it"}, step)]
    }

    published_workflow!(%{project_id: project.id, draft: draft}, opts)
  end

  defp lesson!(site, workflow, text) do
    KnowledgeNote
    |> Ash.Changeset.for_create(
      :learn,
      %{
        memory_id: memory!(site).id,
        workflow_id: workflow.id,
        title: text,
        text: text,
        source: "From 2 answers people refused or sent back",
        about_workflow_id: workflow.id,
        about_step_id: "write",
        about_ask_id: "ask"
      },
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp again(%{lesson: %{id: id}, opts: opts}), do: Ash.get!(KnowledgeNote, id, opts)

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp page(user, query \\ %{}) do
    {:ok, view, _html} = user |> as() |> live(Routes.checks_path(query))
    settled(view)
  end

  # A master who picked every site, or one.
  defp master(ctx, site_id \\ AdminSite.all()) do
    AdminSite.keep(ctx.master, site_id)
    ctx.master
  end

  # A page that stays open reads again when a site is stocked, beside the one that is counted.
  defp closed(view), do: GenServer.stop(view.pid)

  defp press(view, selector) do
    view |> element(selector) |> render_click()
    settled(view)
  end

  defp yes(view, reason) do
    render_submit(view, "question_confirm", %{"reason" => reason})
    settled(view)
  end

  defp state(key, %{site: site}), do: [key] |> Packs.fetch(site.id) |> Map.fetch!(key)

  defp lesson(%{lesson: %{id: id}}, part \\ ""),
    do: "[data-testid=lessons-row][data-lesson='#{id}'] #{part}"

  defp finding(%{finding: %{id: id}}), do: "[data-testid=check-finding][id$='#{id}']"
  defp pack(%{pack: %{key: key}}), do: "[data-testid=checks-pack][data-key='#{key}']"
  defp row(%{site: %{id: id}}), do: "[data-testid=checks-site-row][data-site='#{id}']"

  describe "a master on All sites" do
    test "sees every site's on each tab, each with its site, and is asked to pick none", ctx do
      user = master(ctx)

      for tab <- ~w(checks findings lessons prompts) do
        said = user |> page(tab: tab) |> render() |> unmarked()
        refute said =~ ~r/one site's/i
        refute said =~ ~r/pick a site (at|in) the/i
      end

      checks = page(user)
      findings = page(user, tab: "findings")
      lessons = page(user, tab: "lessons")
      prompts = page(user, tab: "prompts")

      for %{site: site} = of <- [ctx.one, ctx.two] do
        assert has_element?(checks, pack(of) <> " [data-testid=checks-pack-site]", site.name)
        assert has_element?(findings, "[data-testid=finding-site]", site.name)
        assert has_element?(lessons, lesson(of, "[data-testid=lessons-site]"), site.name)
        row = "[data-testid=checks-prompts-row][data-prompt='#{of.prompt}']"
        assert has_element?(prompts, row <> " [data-testid=checks-prompts-site]", site.name)
      end

      # A pack plugins bring is one card, and says on how many sites it is on.
      assert [_once] =
               checks
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-testid=checks-pack][data-key=content]")
               |> Enum.to_list()

      assert has_element?(checks, "[data-key=content] [data-testid=checks-pack-many]", "sites")
    end

    test "narrows the tabs to one site, and the address keeps it", ctx do
      user = master(ctx)
      view = page(user, tab: "lessons", site: ctx.two.site.id)
      assert has_element?(view, lesson(ctx.two))
      refute has_element?(view, lesson(ctx.one))

      view |> with_target("#checks-site") |> render_click("relation_select", %{"id" => "all"})
      assert_patch(view, Routes.checks_path(tab: "lessons"))
      assert view |> settled() |> has_element?(lesson(ctx.one))

      view = page(user, site: ctx.two.site.id)
      assert has_element?(view, pack(ctx.two))
      refute has_element?(view, pack(ctx.one))
      assert has_element?(view, "[data-testid=checks-judge-writer]")
    end

    test "approves, retires and brings back a lesson on its own site", ctx do
      view = page(master(ctx), tab: "lessons")
      view |> form(lesson(ctx.two, "form")) |> render_submit()
      settled(view)
      assert %{state: :fresh, site_id: site_id} = again(ctx.two)
      assert site_id == ctx.two.site.id
      assert %{state: :needs_approval} = again(ctx.one)

      view = page(ctx.master, tab: "lessons", lessons: "active")
      view = press(view, lesson(ctx.two, "[data-testid=lessons-open]"))
      assert has_element?(view, "[data-testid=checks-lessons-site]", ctx.two.site.name)
      press(view, "[data-testid=checks-lessons-retire]")
      assert view |> render() |> unmarked() =~ "Site: #{ctx.two.site.name}."
      yes(view, "It is in the house style.")
      assert %{state: :old, old_reason: "It is in the house style."} = again(ctx.two)

      view = page(ctx.master, tab: "lessons", lessons: "retired")
      press(view, lesson(ctx.two, "[data-testid=lessons-back]"))
      assert %{state: :fresh} = again(ctx.two)
    end

    test "a site switches a pack off and sets a check, and the other keeps its own", ctx do
      view = page(master(ctx), pack: "cms")
      view |> press(row(ctx.two) <> " [data-testid=checks-site-off]") |> yes("It moves this week")
      assert has_element?(view, row(ctx.two) <> "[data-state=off]")
      assert has_element?(view, row(ctx.one) <> "[data-state=on]")
      assert %{off: %{reason: "It moves this week"}} = state("cms", ctx.two)
      assert %{off: nil} = state("cms", ctx.one)

      press(view, "[data-role=gervaz-toast-undo]")
      assert %{off: nil} = state("cms", ctx.two)

      view = page(ctx.master, pack: "content", check: "text.alt_text")

      view
      |> press(row(ctx.two) <> " [data-testid=checks-site-set-note]")
      |> yes("Old pages have none")

      assert has_element?(view, row(ctx.two) <> "[data-state=set]")
      assert has_element?(view, row(ctx.one) <> "[data-state=on]")
    end

    test "a security check of a site still asks a second person", ctx do
      view = page(master(ctx), pack: "content")
      press(view, row(ctx.two) <> " [data-testid=checks-site-off]")
      assert view |> render() |> unmarked() =~ "a second one is asked in Decisions"
      yes(view, "We move to another one")

      assert has_element?(view, row(ctx.two) <> "[data-state=asked]")
      assert %{off: nil} = state("content", ctx.two)
    end

    test "says a finding is fine on its own site", ctx do
      view = page(master(ctx), tab: "findings")
      press(view, finding(ctx.two))
      assert has_element?(view, "[data-testid=checks-finding-site]", ctx.two.site.name)
      view |> press("[data-testid=checks-finding-know]") |> yes("It is decoration.")
      assert %{seen: :known} = Ash.get!(Finding, ctx.two.finding.id, ctx.two.opts)
      assert %{seen: :new} = Ash.get!(Finding, ctx.one.finding.id, ctx.one.opts)
    end

    test "a pack is made for the site that is picked in its window, and for none without", ctx do
      view = page(master(ctx))
      press(view, "[data-testid='checks-head-automation.checks.new_pack']")
      new = form(view, "#checks-packs-form-1-form", %{"form" => %{"name" => "House rules"}})
      given = %{"form" => %{"first" => ["text.links"]}}
      render_submit(new, given)
      assert view |> settled() |> render() =~ "Pick a site."

      view
      |> element("[id^='search-select-checks-packs-form-1'][id$='site_id']")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.two.site.id,
        "label" => ctx.two.site.name
      })

      render_submit(new, given)
      settled(view)
      assert Enum.any?(Ash.read!(CheckPack, ctx.two.opts), &(&1.name == "House rules"))
      refute Enum.any?(Ash.read!(CheckPack, ctx.one.opts), &(&1.name == "House rules"))
      assert has_element?(view, "[data-testid=checks-pack]", "House rules")
    end

    test "each site has its judge in a row, and it is changed there", ctx do
      AI.provider!(AI.stand_in!(),
        actor: ctx.two.admin,
        tenant: ctx.two.site.id,
        models: ["careful"],
        job: "judge",
        fallback: false
      )

      view = page(master(ctx))
      row = &"[data-testid=checks-judge-site][data-site='#{&1.site.id}']"
      assert has_element?(view, row.(ctx.two), "careful")
      assert has_element?(view, row.(ctx.one), "Not set")
      press(view, row.(ctx.two) <> " [data-testid=checks-judge-change]")
      assert view |> render() |> unmarked() =~ "Who judges on #{ctx.two.site.name}"
    end

    test "the loop counts every site in each of its stations", ctx do
      view = page(master(ctx), tab: "lessons")
      view |> form(lesson(ctx.two, "form")) |> render_submit()
      settled(view)

      ones = Week.numbers(ctx.one.admin)
      twos = Week.numbers(ctx.two.admin)
      assert ones.steps > 0
      assert %{proposed: 1, waiting: 1, approved: 0} = ones
      assert %{proposed: 1, waiting: 0, approved: 1} = twos

      every = Week.numbers(%{ctx.master | site_id: nil})

      for {key, one} when is_integer(one) <- ones,
          do: assert(every[key] == one + twos[key], "#{key}")
    end

    test "more sites ask no more of the database", ctx do
      user = master(ctx)

      asked = fn ->
        for tab <- ~w(checks findings lessons prompts) do
          user |> page(tab: tab) |> closed()
          {view, tables} = queries_anywhere(fn -> page(user, tab: tab) end)
          closed(view)
          {tab, Enum.frequencies(tables)}
        end
      end

      two = asked.()
      for name <- ~w(News Club Help), do: stocked!(create_site!(), name)
      assert asked.() == two
    end
  end

  describe "one record by its address" do
    test "opens for a master who picked another site, and is changed on its own", ctx do
      user = master(ctx, ctx.one.site.id)
      two = ctx.two

      view = page(user, tab: "lessons", lessons: "proposed", lesson: two.lesson.id)
      assert has_element?(view, "[data-testid=checks-lessons-site]", two.site.name)

      view = page(user, tab: "findings", finding: two.finding.id)
      assert has_element?(view, "[data-testid=checks-finding-site]", two.site.name)
      view |> press("[data-testid=checks-finding-know]") |> yes("It is decoration.")
      assert %{seen: :known} = Ash.get!(Finding, two.finding.id, two.opts)

      view = page(user, tab: "prompts", prompt: two.prompt)
      assert has_element?(view, "[data-testid=checks-versions-site]", two.site.name)
      assert has_element?(view, "[data-testid=checks-version][data-number='1']")

      view = page(user, pack: two.pack.key, at: two.site.id)
      assert has_element?(view, "[data-testid=checks-pack-drawer]")
    end

    test "is not found by an admin of another site, by address or by event", ctx do
      user = ctx.one.admin
      two = ctx.two

      view = page(user, tab: "lessons", lesson: two.lesson.id)
      refute has_element?(view, "[data-testid=checks-lessons-drawer]")

      for event <- ["approve", "back"] do
        view
        |> with_target("#lessons")
        |> render_click(event, %{
          "request" => two.lesson.id,
          "id" => two.lesson.id,
          "site" => two.site.id,
          "to" => "site"
        })
      end

      assert %{state: :needs_approval} = again(two)

      view = page(user, tab: "findings", finding: two.finding.id)
      assert has_element?(view, "[data-testid=checks-finding-gone]")

      view = page(user, tab: "prompts", prompt: two.prompt)
      assert has_element?(view, "[data-testid=checks-versions-none]")

      for query <- [[pack: two.pack.key], [pack: two.pack.key, at: two.site.id]] do
        view = page(user, query)
        refute render(view) =~ "Blog rules"
      end

      view = page(user, site: two.site.id)
      refute has_element?(view, pack(two))
      assert has_element?(view, pack(ctx.one))

      view
      |> with_target("div:has(> #packs)")
      |> render_click("on", %{"key" => "cms", "site" => two.site.id})

      assert view |> settled() |> render() |> is_binary()
      assert %{off: nil} = state("cms", two)
    end
  end
end
