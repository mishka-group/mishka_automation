# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.TemplatesSetupPart do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.templates", kind: :setup_step, parts: parts} = data) do
    part = %{key: "test_extension.tip", label: "Tip", area: "pick", render: {__MODULE__, :draw}}
    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: ~H(<p data-testid="setup-tip">A tip for {@record.name}</p>)
end

defmodule MishkaAutomationWeb.TemplatesPageTest do
  @moduledoc """
  Templates (#34): the gallery with its chips, search and empty state, all in the address; the
  setup panel walked in order (a jump ahead is refused, the questions are checked), the needs of
  a template, one try in the sandbox that turns its steps as the run goes, and the workflow made
  from it; another extension's block in the panel.
  """
  # serve_localhost!/1 caches the master site for the whole node; one test registers a page parts
  # plugin, and Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Template.ModelKey
  alias MishkaAutomation.{Plugins, Template}
  alias MishkaAutomation.Template.{Channel, Mail}
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomationWeb.Template.Parts
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  @root "/admin/dashboard/automation/templates"
  @public "https://93.184.215.14"

  setup :serve_localhost!
  setup :set_req_test_to_shared
  setup :end_tries

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    create_project!(%{name: "Monitoring"}, actor: admin, tenant: site.id)
    %{site_conn: narrow_conn(site, ["admin:dashboard:automation:*"]), admin: admin}
  end

  defp open(ctx, query \\ "") do
    {:ok, view, _html} = live(ctx.site_conn, @root <> query)
    {view, view |> settled() |> render()}
  end

  test "a card says what a template needs inside its sentence, a connection by its name" do
    needs = [
      ModelKey.need(),
      Channel.need(),
      Mail.need(),
      %{kind: :connection, name: "The service"}
    ]

    assert unmarked(Parts.needs_words(needs)) ==
             ~s(Needs a model key, a channel, a mail provider, the connection "The service")

    assert [ModelKey.need(), Channel.need(), Mail.need()] |> Enum.map(& &1.name) ==
             ["A model key", "A channel", "A mail provider"]

    # A plugin's need with no words of its own there is said by its name.
    assert unmarked(Parts.needs_words([%{kind: :setup, name: "Warehouse"}])) == "Needs Warehouse"
  end

  test "the gallery, its chips, its search and its empty state, in the address", ctx do
    {view, html} = open(ctx)

    for key <-
          ~w(watch_site call_after_approval check_addresses welcome_email daily_digest nightly_cve_check
             share_post share_mastodon check_receipts),
        do: assert(has_element?(view, "[data-testid=template-card-#{key}]"))

    # How it runs and what it needs are said in words.
    watch = "[data-testid=template-card-watch_site]"
    assert has_element?(view, watch, "Starts on a schedule")
    assert has_element?(view, watch, "Needs nothing more")

    chips = %{actor: ctx.admin, site_id: ctx.site.id} |> Template.list() |> Template.groups()
    groups = Enum.map(chips, & &1.value)
    assert ["all", "Content", "Monitoring", "Engineering", "Second brain"] -- groups == []

    for %{value: group, count: count} <- chips,
        do: assert(has_element?(view, ~s|[data-testid="templates-chip-#{group}"]|, "#{count}"))

    refute has_element?(view, "[data-testid=template-card-review_pull]")
    view |> element("[data-testid=templates-more]") |> render_click()
    assert has_element?(view, "[data-testid=template-card-review_pull]")
    refute has_element?(view, "[data-testid=templates-more]")
    assert html =~ "Describe what you want"

    view |> element("[data-testid=templates-chip-Monitoring]") |> render_click()
    assert_patch(view, @root <> "?cat=Monitoring")
    refute has_element?(view, "[data-testid=template-card-call_after_approval]")

    assert has_element?(
             view,
             "#templates-search-form input[type=text][name=q][phx-debounce='300']"
           )

    setup = "[data-testid=templates-setup]"
    assert has_element?(view, setup <> ":not([data-hidden])")

    view |> form("#templates-search-form") |> render_submit(%{"q" => "LIST addresses"})
    assert has_element?(view, setup <> "[data-hidden].hidden")
    assert_patch(view, @root <> "?cat=Monitoring&q=LIST+addresses")
    assert has_element?(view, "[data-testid=template-card-check_addresses]")
    refute has_element?(view, "[data-testid=template-card-watch_site]")

    view |> form("#templates-search-form") |> render_change(%{"q" => "nothing like it"})
    assert_patch(view, @root <> "?cat=Monitoring&q=nothing+like+it")

    assert has_element?(view, "[data-testid=templates-empty]", "No template matches")

    view |> element("[data-testid=templates-show-all]") |> render_click()
    assert_patch(view, @root)
    assert has_element?(view, "[data-testid=template-card-watch_site]")
  end

  describe "a template whose extension is not installed" do
    @sentence "It needs Mishka Blog, which is not installed."

    test "says so on its card, which cannot be pressed", ctx do
      {view, _html} = open(ctx, "?cat=Content")
      card = "[data-testid=template-card-url_to_draft]"

      assert has_element?(view, "[data-testid=template-refused-url_to_draft]", words(@sentence))
      assert has_element?(view, card <> "[disabled]")
      refute has_element?(view, card, words("Use"))
      {view, _html} = open(ctx)
      refute has_element?(view, "[data-testid=template-card-watch_site][disabled]")
    end

    test "is refused from its address and from a forged press, with the reason", ctx do
      for query <- ["?template=url_to_draft&use=1", "?template=url_to_draft&step=1"] do
        assert {:error, {:live_redirect, %{to: @root, flash: flash}}} =
                 live(ctx.site_conn, @root <> query)

        assert unmarked(flash["error"]) == @sentence
      end

      {view, _html} = open(ctx)
      render_click(view, "use", %{"key" => "url_to_draft"})
      assert unmarked(render(view)) =~ @sentence
      refute has_element?(view, "[data-testid=template-use-step-by-step]")
    end

    test "is offered as any other once it is", ctx do
      MishkaAutomation.Test.BlogDesk.install!()
      {view, _html} = open(ctx, "?cat=Content")
      refute has_element?(view, "[data-testid=template-refused-url_to_draft]")

      view |> element("[data-testid=template-card-url_to_draft]") |> render_click()
      assert has_element?(view, "[data-testid=template-use-step-by-step]")
    end
  end

  test "the panel goes in order, checks the questions, tries once and makes the workflow", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
    {view, _html} = open(ctx)

    view |> element("[data-testid=template-card-watch_site]") |> render_click()
    assert_patch(view, @root <> "?template=watch_site&use=1")
    view |> element("[data-testid=template-use-step-by-step]") |> render_click()
    assert_patch(view, @root <> "?step=1&template=watch_site")

    # On a narrow page the panel is below the gallery, so the focus goes to its head.
    assert has_element?(view, "#template-setup-title", words("Watch"))

    assert [["focus", %{"to" => "#template-setup-title"}]] =
             after_submit(view, "template-setup-title")

    assert has_element?(view, "[data-testid=template-card-watch_site]", words("In setup →"))
    assert has_element?(view, "[data-testid=template-steps]", words("Check the address"))
    assert has_element?(view, "[data-testid=template-steps]", words("A person decides"))

    view |> element("[data-testid=template-mark-4]") |> render_click()
    assert unmarked(render(view)) =~ "Finish &quot;Pick&quot; first."

    view |> element("[data-testid=template-next]") |> render_click()
    assert_patch(view, @root <> "?step=3&template=watch_site")

    assert has_element?(view, "[data-testid=template-mark-2] svg"),
           "Connect is done: it needs nothing"

    form = "[data-testid=template-questions] form"

    view
    |> element(form)
    |> render_submit(%{"form" => %{"answers" => %{"address" => "ftp://nope"}}})

    assert unmarked(render(view)) =~ "The address must start with http:// or https://."
    assert has_element?(view, "[data-testid=template-setup][data-step=\"3\"]")

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{"answers" => %{"address" => @public, "approver" => "role:publisher"}}
    })

    assert_patch(view, @root <> "?step=4&template=watch_site")
    assert has_element?(view, "[data-testid=template-try-check]", words("waits"))

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()
    drain()

    assert has_element?(view, "[data-testid=template-try-worked]")
    assert has_element?(view, "[data-testid=template-try-check][data-status=done]")
    assert has_element?(view, "[data-testid=template-try-tell]", words("not needed this time"))

    view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

    [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    {path, flash} = assert_redirect(view)
    assert path == MishkaAutomationWeb.Routes.builder_path(workflow.id)

    assert unmarked(flash["info"]) =~
             ~s("#{workflow.name}" was created as a draft from the template.)

    assert workflow.level == 2
    refute workflow.template_try

    assert [_check, %{"settings" => %{"answered_by" => ["role:publisher"]}}] =
             workflow.draft["steps"]
  end

  test "the window and the set-up say at which level it starts, and why", ctx do
    said = "its own approval step asks you before anything is saved or sent"

    for {template, starts, made} <- [
          {"watch_site", "Level 2: " <> said, "a draft at level 2: " <> said},
          {"check_addresses", "Level 1, asks before every step",
           "a draft at level 1: every step asks you"}
        ] do
      {window, _html} = open(ctx, "?template=#{template}&use=1")
      assert has_element?(window, "[data-testid=template-use-window]", made)

      assert has_element?(
               window,
               "[data-testid=template-use-window] [data-testid=template-level]",
               starts
             )

      {setup, _html} = open(ctx, "?template=#{template}")
      assert has_element?(setup, "[data-testid=template-level]", starts)

      for view <- [window, setup] do
        assert has_element?(view, "[data-testid=template-level-why]", "would start at level 2") ==
                 String.starts_with?(starts, "Level 1")
      end
    end
  end

  test "the window asks A few questions only of a template that has questions", ctx do
    {asking, _html} = open(ctx, "?template=watch_site&use=1")
    assert has_element?(asking, "[data-testid=template-use-window]", "A few questions")

    {plain, _html} = open(ctx, "?template=check_addresses&use=1")
    assert has_element?(plain, "[data-testid=template-use-window] input[name='form[name]']")
    refute has_element?(plain, "[data-testid=template-use-window]", "A few questions")
  end

  test "Use opens a window: a name typed, Create opens the builder with the template's steps",
       ctx do
    {view, _html} = open(ctx)

    view |> element("[data-testid=template-card-watch_site]") |> render_click()
    assert_patch(view, @root <> "?template=watch_site&use=1")
    assert_push_event(view, "gervaz:exec-js", %{target: "template-use-window"})

    assert has_element?(
             view,
             "[data-testid=template-use-window] input[value='Watch a site and tell a person']"
           )

    view
    |> element("[data-testid=template-use-window] form[phx-submit=save]")
    |> render_submit(%{
      "form" => %{
        "name" => "Watch the shop",
        "answers" => %{"address" => @public, "approver" => "role:publisher"}
      }
    })

    [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    {path, flash} = assert_redirect(view)
    assert path == MishkaAutomationWeb.Routes.builder_path(workflow.id)
    assert flash["info"] =~ "Watch the shop"
    assert workflow.name == "Watch the shop"
    assert workflow.state == :draft
    assert workflow.level == 2
    refute workflow.template_try
    assert workflow.template_key == "watch_site"

    assert [%{"settings" => %{"url" => @public}}, %{"settings" => approval}] =
             workflow.draft["steps"]

    assert approval["answered_by"] == ["role:publisher"]
    assert [] = MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "a refused name or answer stays in the Use window with its sentence", ctx do
    {view, _html} = open(ctx, "?template=watch_site&use=1")
    form = "[data-testid=template-use-window] form[phx-submit=save]"
    good = %{"address" => @public, "approver" => "role:publisher"}

    view |> element(form) |> render_submit(%{"form" => %{"name" => "  ", "answers" => good}})
    assert has_element?(view, "[data-testid=template-use-window]", "Give the workflow a name.")

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{"name" => "Mine", "answers" => %{good | "address" => "ftp://x"}}
    })

    assert has_element?(
             view,
             "[data-testid=template-use-window]",
             "The address must start with http:// or https://."
           )

    view
    |> element(form)
    |> render_submit(%{"form" => %{"name" => "Mine", "answers" => %{good | "address" => ""}}})

    assert has_element?(view, "[data-testid=template-use-window]", "This is needed.")

    assert [] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    refute render(view) =~ "was created"
  end

  test "the Use window picks the project the draft is made in, and another may be picked", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    blog = create_project!(%{name: "Bloom Shop Blog"}, opts)
    general = create_project!(%{name: "General"}, opts)
    form = "[data-testid=template-use-window] form[phx-submit=save]"

    {view, _html} = open(ctx, "?template=welcome_email&use=1")
    assert has_element?(view, ~s(#{form} [name="form[project_id]"][value="#{general.id}"]))
    view |> element(form) |> render_submit(%{"form" => %{"name" => "Mine"}})
    assert [%{project_id: id}] = MishkaAutomation.list_workflows!(opts)
    assert id == general.id

    {view, _html} = open(ctx, "?template=welcome_email&use=1")

    view
    |> element("[id^=search-select-template-use][id$=-project_id]")
    |> render_hook("relation_select", %{
      "filter" => "project_id",
      "id" => blog.id,
      "label" => "Bloom Shop Blog"
    })

    view |> element(form) |> render_submit(%{"form" => %{"name" => "For the blog"}})
    made = MishkaAutomation.list_workflows!(opts)
    assert Enum.find(made, &(unmarked(&1.name) == "For the blog")).project_id == blog.id
  end

  test "a try whose check does not go well says so, and never that it worked", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 500, "down"))
    {view, _html} = open(ctx, "?template=watch_site&step=3")

    view
    |> element("[data-testid=template-questions] form")
    |> render_submit(%{
      "form" => %{"answers" => %{"address" => @public, "approver" => "user:" <> ctx.admin.id}}
    })

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()
    drain()

    assert has_element?(view, "[data-testid=template-try-check][data-status=not_well]")
    assert has_element?(view, "[data-testid=template-try-check]", "unhealthy")
    assert has_element?(view, "[data-testid=template-try-unwell]", words("did not go well"))
    refute has_element?(view, "[data-testid=template-try-worked]")

    # The person its card asks goes by name, never by the key the step keeps.
    asked = view |> element("[data-testid=template-try-tell]") |> render() |> unmarked()
    assert asked =~ "It would ask: " <> MishkaAutomation.People.shown(ctx.admin, ctx.admin)
    refute asked =~ "user:"
  end

  test "the digest picks its tool from the site's, and asks for one where the usual is missing",
       ctx do
    MishkaCmsCore.Test.Installer.register!(
      MishkaAutomation.Test.Hooks.Tools,
      MishkaCmsCore.Agent.Operation.event()
    )

    key = fn ->
      %{actor: ctx.admin, site_id: ctx.site.id}
      |> MishkaAutomation.Template.DailyDigest.setup_keys()
      |> Enum.find(&(&1[:name] == :tool))
    end

    offered = Enum.map(key.()[:options], &elem(&1, 1))
    assert "automation_test:project:read" in offered
    refute "automation_test:project:create" in offered
    refute "blog:blog_post:read" in offered
    refute key.()[:more]

    {view, _html} = open(ctx, "?template=daily_digest&use=1")
    form = "[data-testid=template-use-window] form[phx-submit=save]"

    view
    |> element(form)
    |> render_submit(%{
      "form" => %{"name" => "Mine", "answers" => %{"to" => "team@example.org"}}
    })

    assert has_element?(view, "[data-testid=template-use-window]", "This is needed.")
    assert [] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "This is needed. leaves a field as soon as it is filled", ctx do
    {view, _html} = open(ctx, "?template=watch_site&use=1")
    form = "[data-testid=template-use-window] form[phx-submit=save]"
    answers = %{"address" => "", "approver" => "role:publisher"}

    view |> element(form) |> render_submit(%{"form" => %{"name" => "Mine", "answers" => answers}})
    assert has_element?(view, "[data-testid=template-use-window]", "This is needed.")

    view
    |> element(form)
    |> render_change(%{
      "form" => %{"name" => "Mine", "answers" => %{answers | "address" => @public}},
      "_target" => ["form", "answers", "address"]
    })

    refute has_element?(view, "[data-testid=template-use-window]", "This is needed.")
  end

  test "the Use window warns of each missing connection, and closes back to the address", ctx do
    {view, _html} = open(ctx, "?template=call_after_approval&use=1")
    assert_push_event(view, "gervaz:exec-js", %{target: "template-use-window"})

    assert has_element?(view, "[data-testid=template-use-need]", "The service")
    assert has_element?(view, "[data-testid=template-use-create]")

    view |> render_hook("use_close", %{})
    assert_patch(view, @root <> "?template=call_after_approval")
  end

  test "Back asks over a typed Use window, whose answers Discard forgets", ctx do
    {view, _html} = open(ctx, "?template=watch_site&use=1")
    refute Leaving.armed?(view)

    view
    |> form("#template-use-window form[id^=template-use-]")
    |> render_change(%{"form" => %{"name" => "Half typed"}})

    typed = "#template-use-window input[value='Half typed']"
    Leaving.assert_window_held(view, @root <> "?template=watch_site", typed, patch: true)

    {again, _html} = open(ctx, "?template=watch_site&use=1")
    refute has_element?(again, typed)
  end

  describe "what was typed in the Use window" do
    @link "/admin/dashboard/automation/hub"
    @typed %{"name" => "Watch the shop", "answers" => %{"address" => @public}}

    # Typed in the window of a card, then "Set up step by step".
    defp step_by_step(ctx, card) do
      {view, _html} = open(ctx)
      view |> element("[data-testid=template-card-#{card}]") |> render_click()
      typed = if card == "watch_site", do: @typed, else: Map.take(@typed, ["name"])

      view
      |> form("#template-use-window form[id^=template-use-]")
      |> render_change(%{"form" => typed})

      view |> element("[data-testid=template-use-step-by-step]") |> render_click()
      view
    end

    defp to_questions(view) do
      if has_element?(view, "[data-testid=template-setup][data-step='1']"),
        do: view |> element("[data-testid=template-next]") |> render_click()

      if has_element?(view, "[data-testid=template-setup][data-step='2']"),
        do: view |> element("[data-testid=template-next]") |> render_click()

      view
    end

    @questions "[data-testid=template-questions]"

    test "goes along to Set up step by step", ctx do
      view = ctx |> step_by_step("watch_site") |> to_questions()
      assert has_element?(view, @questions <> " input[value='Watch the shop']")
      assert has_element?(view, @questions <> " input[value='#{@public}']")
    end

    test "goes along when the window opened with what was kept, on a card that is not the first",
         ctx do
      name = @questions <> " input[value='Watch the shop']"
      view = ctx |> step_by_step("check_addresses") |> to_questions()
      assert has_element?(view, name)

      # The page left without the question, as by a closed tab, and the card pressed again.
      {again, _html} = open(ctx)
      again |> element("[data-testid=template-card-check_addresses]") |> render_click()
      assert has_element?(again, "#template-use-window input[value='Watch the shop']")
      again |> element("[data-testid=template-use-step-by-step]") |> render_click()
      assert again |> to_questions() |> has_element?(name)
    end

    test "This is needed. leaves a question of the panel as soon as it is answered", ctx do
      {view, _html} = open(ctx)
      view |> element("[data-testid=template-card-watch_site]") |> render_click()
      view |> element("[data-testid=template-use-step-by-step]") |> render_click()
      to_questions(view)
      needed = "This is needed."

      # As the browser sends it: every field the form holds, and which one was typed in.
      type = fn field, typed ->
        view
        |> form(@questions <> " form[phx-submit=save]", %{"form" => typed})
        |> render_change(%{"_target" => ["form" | field]})
      end

      type.(["name"], %{"name" => "Watch the shop"})
      type.(["answers", "address"], %{"answers" => %{"address" => ""}})
      assert has_element?(view, @questions, needed)

      type.(["answers", "address"], %{"answers" => %{"address" => @public}})
      refute has_element?(view, @questions, needed)

      type.(["answers", "address"], %{"answers" => %{"address" => ""}})
      view |> element(@questions <> " form[phx-submit=save]") |> render_submit()
      assert has_element?(view, @questions, needed)

      type.(["answers", "address"], %{"answers" => %{"address" => @public}})
      refute has_element?(view, @questions, needed)
    end

    test "comes back to the window as it was changed in the panel since", ctx do
      view = ctx |> step_by_step("watch_site") |> to_questions()

      view
      |> element(@questions <> " form")
      |> render_change(%{"form" => %{@typed | "name" => "Watch both shops"}})

      view |> element("[data-testid=template-card-watch_site]") |> render_click()
      refute Leaving.asks?(view)
      assert has_element?(view, "#template-use-window input[value='Watch both shops']")
    end

    test "is asked about before a link off the page, and Discard forgets it", ctx do
      {fresh, _html} = open(ctx, "?template=watch_site&step=3")
      refute Leaving.armed?(fresh)

      view = step_by_step(ctx, "watch_site")
      assert Leaving.armed?(view)
      # The panel's own steps are addresses, so Back is not held over it.
      assert has_element?(view, "#admin-leave-guard[data-forms=false]")

      Leaving.leave(view, @link)
      assert Leaving.asks?(view)

      assert has_element?(
               view,
               "[data-role=gervaz-question]",
               "What you typed or chose on this page"
             )

      render_click(view, "question_cancel", %{})
      assert view |> to_questions() |> has_element?(@questions <> " input[value='#{@public}']")

      Leaving.leave(view, @link)
      render_submit(view, "question_confirm", %{})
      assert_redirect(view, @link)

      {again, _html} = open(ctx, "?template=watch_site&step=3")
      refute has_element?(again, @questions <> " input[value='#{@public}']")
      refute Leaving.armed?(again)
    end

    test "is asked about before another card takes its place", ctx do
      view = step_by_step(ctx, "watch_site")
      card = element(view, "[data-testid=template-card-check_addresses]")

      render_click(card)
      assert Leaving.asks?(view)
      render_click(view, "question_cancel", %{})
      assert has_element?(view, "[data-testid=template-setup] h2", words("Watch a site"))

      render_click(card)
      render_submit(view, "question_confirm", %{})
      assert_patch(view, @root <> "?template=check_addresses&use=1")
      refute has_element?(view, "#template-use-window input[value='Watch the shop']")
      refute Leaving.armed?(view)
    end

    test "thrown away with the window is gone from the panel too", ctx do
      {view, _html} = open(ctx, "?template=watch_site&use=1")

      view
      |> form("#template-use-window form[id^=template-use-]")
      |> render_change(%{"form" => @typed})

      render_click(view, "use_close", %{})
      render_submit(view, "question_confirm", %{})
      # The panel starts over, and only then tells the page that it holds nothing typed.
      _ = render(view)
      refute Leaving.armed?(view)
      refute view |> to_questions() |> has_element?(@questions <> " input[value='#{@public}']")
    end
  end

  test "the head offers Describe what you want and Start empty, each opening the New workflow form on its answer",
       ctx do
    for {key, label} <- [{"describe", "Describe what you want"}, {"start_empty", "Start empty"}] do
      {view, _html} = open(ctx, "")
      button = "[data-testid=templates-header-#{key}]"
      refute has_element?(view, button, "Sample")
      view |> element(button, label) |> render_click()
      start = String.replace_prefix(key, "start_", "")
      assert_redirect(view, "/admin/dashboard/automation/workflows?new=#{start}")
    end
  end

  test "where no template matches, the assistant is offered instead", ctx do
    {view, _html} = open(ctx, "?q=nothing-is-called-this")

    assert has_element?(
             view,
             "[data-testid=templates-empty]",
             "You can also describe what you want"
           )

    view |> element("[data-testid=templates-empty-describe]") |> render_click()
    assert_redirect(view, "/admin/dashboard/automation/workflows?new=describe")
  end

  test "a template that declares a usual cost shows it in the Pick step and the Use window, one that does not shows its steps' cost",
       ctx do
    :ok = Installer.register!(MishkaAutomation.Test.Hooks.Templates, Plugins.event(:templates))

    {view, _html} = open(ctx, "?template=test_ext.ping")
    assert has_element?(view, "[data-testid=template-step-pick] [data-testid=template-cost]")

    assert has_element?(
             view,
             "[data-testid=template-step-pick] [data-testid=template-cost]",
             ~r/Usual cost\s+About \$0\.02 a run/
           )

    {view, _html} = open(ctx, "?template=test_ext.ping&use=1")

    assert has_element?(
             view,
             "[data-testid=template-use-window] [data-testid=template-cost]",
             ~r/Usual cost\s+About \$0\.02 a run/
           )

    {view, _html} = open(ctx, "?template=watch_site")

    assert has_element?(
             view,
             "[data-testid=template-step-pick] [data-testid=template-cost]",
             ~r/Usual cost\s+No model cost, it has no AI step/
           )

    {view, _html} = open(ctx, "?template=watch_site&use=1")

    assert has_element?(
             view,
             "[data-testid=template-use-window] [data-testid=template-cost]",
             ~r/Usual cost\s+No model cost, it has no AI step/
           )
  end

  describe "a saved template whose setup asks which connection to use" do
    setup ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      [project] = MishkaAutomation.list_projects!(opts)

      draft = %{
        "meta" => %{"name" => "Call home"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "call",
            "group" => "main",
            "type" => "http",
            "name" => "Call",
            "settings" => %{"url" => "/ping", "connection" => "Home API"}
          }
        ]
      }

      workflow = create_workflow!(%{project_id: project.id, draft: draft}, opts)

      {:ok, saved} =
        MishkaAutomation.save_template(
          %{
            workflow_id: workflow.id,
            name: "Home call",
            who: :site,
            asks: ["connection", "approver"]
          },
          opts
        )

      MishkaAutomation.create_connection!(
        %{
          name: "Shop API",
          kind: "bearer",
          base_url: "https://shop.example.com",
          secret: "a-long-enough-secret"
        },
        opts
      )

      %{key: "saved." <> saved.id}
    end

    test "the Connect step names the connection answered, not the one in the saved draft", ctx do
      {view, _html} = open(ctx, "?template=#{ctx.key}&step=3")

      assert has_element?(view, "[data-testid='template-questions']")

      view
      |> element("[data-testid=template-mark-2]")
      |> render_click()

      assert has_element?(view, "[data-testid='template-need-Home API']")
      assert has_element?(view, "[data-testid=template-needs-warning]")

      view |> element("[data-testid=template-mark-3]") |> render_click()

      view
      |> element("[data-testid=template-questions] form")
      |> render_change(%{
        "form" => %{"answers" => %{"connection" => "Shop API", "approver" => "role:editor"}}
      })

      view |> element("[data-testid=template-mark-2]") |> render_click()

      refute has_element?(view, "[data-testid='template-need-Home API']")
      assert has_element?(view, "[data-testid='template-need-Shop API']")
      assert has_element?(view, "[data-testid=template-need-connected]")
      refute has_element?(view, "[data-testid=template-needs-warning]")
    end

    test "the Use window warns about the connection answered, and about none when it is made",
         ctx do
      {view, _html} = open(ctx, "?template=#{ctx.key}&use=1")

      assert has_element?(
               view,
               "[data-testid=template-use-need]",
               words("Home API is not connected")
             )

      form = "[data-testid=template-use-window] form[phx-submit=save]"

      view
      |> element(form)
      |> render_change(%{
        "form" => %{
          "name" => "Mine",
          "answers" => %{"connection" => "Shop API", "approver" => "role:editor"}
        }
      })

      refute has_element?(view, "[data-testid=template-use-need]")

      view
      |> element(form)
      |> render_change(%{
        "form" => %{
          "name" => "Mine",
          "answers" => %{"connection" => "Other API", "approver" => "role:editor"}
        }
      })

      assert has_element?(
               view,
               "[data-testid=template-use-need]",
               words("Other API is not connected")
             )

      refute unmarked(render(view)) =~ "Home API is not connected"
    end
  end

  test "choosing another card drops a try that was not kept", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
    {view, _html} = open(ctx, "?template=check_addresses&step=4")

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()
    assert [_try] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)

    view |> element("[data-testid=template-card-watch_site]") |> render_click()
    assert has_element?(view, "[data-testid=template-setup][data-step=\"1\"]")
    assert [] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "a template that needs a connection says so and offers to connect it", ctx do
    {view, _html} = open(ctx, "?template=call_after_approval&step=2")

    assert has_element?(view, "[data-testid='template-need-The service']", "The service")
    assert has_element?(view, "[data-testid=template-needs-warning]", "One connection is missing")
    assert has_element?(view, "[data-testid=template-need-connect]")

    MishkaAutomation.create_connection!(
      %{
        name: "The service",
        kind: "bearer",
        base_url: "https://service.example.com",
        secret: "a-long-enough-secret"
      },
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    {view, _html} = open(ctx, "?template=call_after_approval&step=2")
    assert has_element?(view, "[data-testid=template-need-connected]")
    refute has_element?(view, "[data-testid=template-needs-warning]")
  end

  describe "a template that works with a code host" do
    @needed "[data-testid=template-needs-warning]"
    @asked "select[name*='[connection]']"

    test "takes the site's one connection to it, whatever its name", ctx do
      {view, _html} = open(ctx, "?template=issue_to_pr&step=2")
      assert has_element?(view, @needed)

      # One of another kind is none of it.
      connect!(ctx, "Something else", "bearer")
      connect!(ctx, "Our code", "github")
      settled(view)
      assert has_element?(view, "[data-testid='template-need-Our code']", "Connected")
      refute has_element?(view, @needed)

      {view, _html} = open(ctx, "?template=issue_to_pr&step=3")
      assert has_element?(view, @asked <> " option[selected][value='Our code']")
      refute has_element?(view, @asked <> " option[value='GitHub']")

      {view, _html} = open(ctx, "?template=issue_to_pr&use=1")
      refute has_element?(view, "[data-testid=template-use-need]", "GitHub")
      assert has_element?(view, @asked <> " option[selected][value='Our code']")
    end

    test "has a person pick when there are several, and takes its own name first", ctx do
      connect!(ctx, "Our code", "github")
      connect!(ctx, "Their code", "github")

      {view, _html} = open(ctx, "?template=issue_to_pr&step=2")
      refute has_element?(view, "[data-testid='template-need-GitHub']", "Missing")
      refute has_element?(view, @needed)

      {view, _html} = open(ctx, "?template=issue_to_pr&step=3")
      refute has_element?(view, @asked <> " option[selected][value*=code]")
      assert has_element?(view, @asked <> " option[value='Their code']")

      connect!(ctx, "GitHub", "github")
      {view, _html} = open(ctx, "?template=issue_to_pr&step=3")
      assert has_element?(view, @asked <> " option[selected][value='GitHub']")
    end

    defp connect!(ctx, name, kind) do
      MishkaAutomation.create_connection!(
        %{
          name: name,
          kind: kind,
          base_url: "https://api.example.com",
          secret: "a-long-enough-secret"
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )
    end
  end

  test "a template that sends an email says when the site has no mail provider", ctx do
    need = ~s([data-testid="template-need-A mail provider"])

    {view, _html} = open(ctx, "?template=welcome_email&step=2")
    assert has_element?(view, need, "Connected")

    {:ok, _none} = MishkaCmsCore.Settings.put("mailer.provider", "none", site_id: ctx.site.id)

    {view, _html} = open(ctx, "?template=welcome_email&step=2")
    assert has_element?(view, need <> " a[href*='tab=email']", "Set it up")

    {view, _html} = open(ctx, "?template=welcome_email&use=1")
    window = view |> element("[data-testid=template-use-need]") |> render()
    assert unmarked(window) =~ "A mail provider is not set up on this site yet."

    {view, _html} = open(ctx, "?template=watch_site&use=1")
    refute has_element?(view, "[data-testid=template-use-need]")
  end

  test "a template that posts to a channel says where one is made, before Create", ctx do
    MishkaAutomation.Test.BlogDesk.install!()
    need = ~s([data-testid="template-need-A channel"])

    {view, _html} = open(ctx, "?template=share_post&step=2")
    assert has_element?(view, need <> " a[href*='section=channels']", "Set it up")

    {view, _html} = open(ctx, "?template=share_post&use=1")
    assert has_element?(view, "[data-testid=template-use-need] a[href*='section=channels']")

    said = view |> element("[data-testid=template-use-need]", "A channel") |> render()
    assert unmarked(said) =~ "is not set up on this site yet. An admin makes one under Settings"
  end

  test "an example address is a placeholder to type over, never an answer", ctx do
    {view, _html} = open(ctx, "?template=daily_digest&use=1")
    to = "[data-testid=template-use-window] input[name*='[to]']"
    assert has_element?(view, to <> "[placeholder='editors@example.com']")
    refute has_element?(view, to <> "[value]:not([value=''])")
  end

  test "a connection made in another tab ticks the need off without a reload", ctx do
    {view, _html} = open(ctx, "?template=call_after_approval&step=2")
    assert has_element?(view, "[data-testid=template-needs-warning]", "One connection is missing")

    MishkaAutomation.create_connection!(
      %{
        name: "The service",
        kind: "bearer",
        base_url: "https://service.example.com",
        secret: "a-long-enough-secret"
      },
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    settled(view)

    assert has_element?(view, "[data-testid=template-need-connected]")
    refute has_element?(view, "[data-testid=template-needs-warning]")
  end

  describe "Connect checks the connection when it is saved" do
    defp connect(ctx) do
      {view, _html} = open(ctx, "?template=call_after_approval&step=2")
      view |> element("[data-testid=template-need-connect]") |> render_click()
      view
    end

    defp save(view) do
      [form_id] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#template-connect-window form")
        |> LazyHTML.attribute("id")

      view
      |> form("#" <> form_id)
      |> render_submit(%{
        "form" => %{"base_url" => @public, "secret" => "a-long-enough-secret"}
      })

      view |> settled() |> render()
    end

    # The panel is sticky, so whatever is drawn in it stays under the admin's top bar.
    test "the window stands beside the panel that asks for it, not in it", ctx do
      view = connect(ctx)

      assert has_element?(view, "#template-connect-window")
      assert has_element?(view, "[data-testid=template-setup]")
      refute has_element?(view, "[data-testid=template-setup] #template-connect-window")
    end

    test "a refused check keeps the form open with the reason, and saves nothing", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 401, "token_expired"))
      view = connect(ctx)

      html = save(view)

      assert has_element?(view, "#template-connect-window")
      assert html =~ "The check failed"
      assert html =~ "401"
      refute html =~ "is connected"
      assert [] == MishkaAutomation.list_connections!(actor: ctx.admin, tenant: ctx.site.id)
      refute has_element?(view, "[data-testid=template-need-connected]")
    end

    test "a passing check saves it, closes the form and says the check passed", ctx do
      stub_net(&Req.Test.json(&1, %{"ok" => true}))
      view = connect(ctx)

      html = save(view)

      assert unmarked(html) =~ "The service is connected. The check passed."
      refute has_element?(view, "#template-connect-window")
      assert has_element?(view, "[data-testid=template-need-connected]")

      assert [%{name: name}] =
               MishkaAutomation.list_connections!(actor: ctx.admin, tenant: ctx.site.id)

      assert unmarked(to_string(name)) == "The service"
    end
  end

  test "another extension draws a block in the setup panel", ctx do
    :ok = Installer.register!(MishkaAutomation.Test.TemplatesSetupPart, PageParts.event())
    {view, _html} = open(ctx, "?template=watch_site")

    assert has_element?(
             view,
             "[data-testid=setup-tip]",
             "A tip for Watch a site and tell a person"
           )
  end

  test "a template featured on the site is marked on its card, live", ctx do
    {view, _html} = open(ctx)
    ref = watch_telemetry([MishkaCmsCoreWeb.Live.Admin.LivePage.settled_event()])
    refute has_element?(view, "[data-testid=template-featured-watch_site]")

    {:ok, _row} =
      MishkaAutomation.feature_template("watch_site", actor: ctx.admin, tenant: ctx.site.id)

    assert_receive {[:mishka_cms, :live_page, :settled], ^ref, _counts, _page}
    render_async(view)
    assert has_element?(view, "[data-testid=template-featured-watch_site]", "Featured")
    refute has_element?(view, "[data-testid=template-featured-check_addresses]")
  end

  test "the Featured toggle of the Use window features a template on the site, for its admin only",
       ctx do
    {view, _html} = open(ctx, "?template=check_addresses&use=1")
    refute has_element?(view, "[data-testid=template-use-window]", "Featured for everyone")

    view
    |> element("#template-feature-form")
    |> render_change(%{"featured" => "true"})

    assert render(view) =~ "is featured for everyone on this site."
    assert has_element?(view, "#template-feature-toggle[checked]")
    assert ["check_addresses"] = Map.keys(Template.featured(ctx.site.id, ctx.admin))

    view
    |> element("#template-feature-form")
    |> render_change(%{"featured" => "false"})

    refute has_element?(view, "#template-feature-toggle[checked]")
    assert %{} == Template.featured(ctx.site.id, ctx.admin)

    reader = narrow_conn(ctx.site, ["admin:dashboard:automation:workflow"])
    {:ok, view, _html} = live(reader, @root <> "?template=check_addresses&use=1")
    assert has_element?(view, "[data-testid=template-use-window]")
    refute has_element?(view, "[data-testid=template-feature]")
  end

  describe "a master" do
    setup %{conn: conn} do
      boss =
        MishkaCmsCore.Accounts.User
        |> Ash.Query.filter_input(%{email: "boss@example.com"})
        |> Ash.read_one!(authorize?: false)

      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      cache_site(shop)
      create_project!(%{name: "Monitoring"}, actor: boss, tenant: shop.id)
      %{boss: boss, shop: shop, master_conn: conn}
    end

    defp as_master(ctx, query) do
      {:ok, view, _html} = live(ctx.master_conn, @root <> query)
      render_async(view)
      view
    end

    defp made(ctx, site), do: MishkaAutomation.list_workflows!(actor: ctx.boss, tenant: site.id)

    # The master picks a site in a form's Site combobox, as the browser does when an option of its
    # list is clicked.
    defp pick_site(view, form, site) do
      view
      |> element("[id^=search-select-#{form}][id$=-site_id]")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => site.id,
        "label" => site.name
      })

      view
    end

    defp site_value(form, site), do: "[id^=#{form}] input[name=site_id][value='#{site.id}']"

    test "on All sites, Use asks for the site last, makes the workflow there and opens the builder",
         ctx do
      view = as_master(ctx, "?template=check_addresses&use=1")
      use_form = "[data-testid=template-use-window] form[phx-submit=save]"

      assert has_element?(view, "[id^=template-use-] [role=combobox][phx-value-filter=site_id]")
      refute render(view) =~ "top bar"

      view |> element(use_form) |> render_submit(%{"form" => %{"name" => "Check the shop"}})

      assert has_element?(
               view,
               "[data-testid=template-use-window]",
               "Pick the site to make it on."
             )

      assert [] = made(ctx, ctx.shop)

      pick_site(view, "template-use-", ctx.shop)
      assert_patch(view, @root <> "?site=#{ctx.shop.id}&template=check_addresses&use=1")

      view |> element(use_form) |> render_submit(%{"form" => %{"name" => "Check the shop"}})

      assert [workflow] = made(ctx, ctx.shop)
      assert [] = made(ctx, ctx.site)
      assert workflow.name == "Check the shop"
      assert {path, _flash} = assert_redirect(view)
      assert path == MishkaAutomationWeb.Routes.builder_path(workflow.id)
    end

    test "the Use window reads what the template needs on the site picked", ctx do
      opts = [actor: ctx.boss, tenant: ctx.shop.id]

      MishkaAutomation.create_connection!(
        %{
          name: "The service",
          kind: "bearer",
          base_url: "https://service.example.com",
          secret: "a-long-enough-secret"
        },
        opts
      )

      view = as_master(ctx, "?template=call_after_approval&use=1")
      refute has_element?(view, "[data-testid=template-use-need]")

      pick_site(view, "template-use-", ctx.site)
      assert has_element?(view, "[data-testid=template-use-need]", "The service")

      pick_site(view, "template-use-", ctx.shop)
      refute has_element?(view, "[data-testid=template-use-need]")
    end

    test "with one site picked in the top bar the master is its admin: no Site field, made there",
         ctx do
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(ctx.boss, ctx.shop.id)
      view = as_master(ctx, "?template=check_addresses&use=1&site=#{ctx.site.id}")
      refute has_element?(view, "[id^=template-use-] [role=combobox][phx-value-filter=site_id]")

      view
      |> element("[data-testid=template-use-window] form[phx-submit=save]")
      |> render_submit(%{"form" => %{"name" => "Check the shop", "site_id" => ctx.site.id}})

      assert [_workflow] = made(ctx, ctx.shop)
      assert [] = made(ctx, ctx.site)
      assert {_path, _flash} = assert_redirect(view)
    end

    test "on All sites the Site field starts empty: nothing picks the site for the master", ctx do
      view = as_master(ctx, "?template=check_addresses&use=1")
      assert has_element?(view, "[id^=template-use-] [role=combobox][phx-value-filter=site_id]")

      for site <- [ctx.site, ctx.shop],
          do: refute(has_element?(view, site_value("template-use-", site)))

      refute has_element?(view, "[data-testid=template-feature]")
    end

    test "the Featured toggle acts on the site picked, and is not offered before one is", ctx do
      view = as_master(ctx, "?template=check_addresses&use=1")
      refute has_element?(view, "[data-testid=template-feature]")

      pick_site(view, "template-use-", ctx.shop)
      view |> element("#template-feature-form") |> render_change(%{"featured" => "true"})

      assert ["check_addresses"] = Map.keys(Template.featured(ctx.shop.id, ctx.boss))
      assert %{} == Template.featured(ctx.site.id, ctx.boss)
    end

    test "the site in the address survives a reload", ctx do
      view = as_master(ctx, "?template=check_addresses&use=1&site=#{ctx.shop.id}")
      assert has_element?(view, site_value("template-use-", ctx.shop))

      view
      |> element("[data-testid=template-use-window] form[phx-submit=save]")
      |> render_submit(%{"form" => %{"name" => "Check the shop"}})

      assert [_workflow] = made(ctx, ctx.shop)
    end

    test "step by step asks for the site last in Pick, then makes the workflow there", ctx do
      view = as_master(ctx, "?template=step.http&step=4")
      assert_patch(view, @root <> "?step=1&template=step.http")
      assert has_element?(view, "[data-testid=template-site-picker] [role=combobox]")

      view |> element("[data-testid=template-next]") |> render_click()
      assert unmarked(render(view)) =~ "Pick the site to set it up on first."
      assert has_element?(view, "[data-testid=template-setup][data-step=\"1\"]")

      pick_site(view, "template-site-form", ctx.shop)
      assert_patch(view, @root <> "?site=#{ctx.shop.id}&step=1&template=step.http")

      view |> element("[data-testid=template-next]") |> render_click()
      assert has_element?(view, "[data-testid=template-site]", words("On shop"))
      view |> element("[data-testid=template-next]") |> render_click()

      view
      |> element("[data-testid=template-next]", "Run it once in the sandbox")
      |> render_click()

      view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

      assert [workflow] = made(ctx, ctx.shop)
      assert [] = made(ctx, ctx.site)
      assert unmarked(workflow.template_key) == "step.http"
      assert {path, _flash} = assert_redirect(view)
      assert path == MishkaAutomationWeb.Routes.builder_path(workflow.id)
    end
  end

  test "a site admin has no Site field and makes the workflow on their own site", ctx do
    {view, _html} = open(ctx, "?template=check_addresses&use=1")
    refute has_element?(view, "[role=combobox][phx-value-filter=site_id]")
    refute has_element?(view, "[data-testid=template-site-picker]")
    refute has_element?(view, "[data-testid=template-site]")

    {view, _html} = open(ctx, "?template=check_addresses&use=1&site=#{create_site!().id}")

    view
    |> element("[data-testid=template-use-window] form[phx-submit=save]")
    |> render_submit(%{"form" => %{"name" => "Mine", "site_id" => create_site!().id}})

    assert [_workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
  end

  test "One step type's Use it in a new workflow sets up a draft with one step of it", ctx do
    {:ok, view, _html} = live(ctx.site_conn, "/admin/dashboard/automation/library/steps/http")

    {:error, {:live_redirect, %{to: to}}} =
      view |> element("[data-testid=step-type-header-new_workflow]") |> render_click()

    assert to == @root <> "?template=step.http"

    {view, _html} = open(ctx, "?template=step.http&step=4")
    assert has_element?(view, "[data-testid=template-try-http]", "waits")

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()

    assert has_element?(
             view,
             "[data-testid=template-try-refused]",
             "Correct it in the builder first"
           )

    view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

    [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    assert {"/admin/dashboard/automation/workflows/" <> _edit, _flash} = assert_redirect(view)
    assert [%{"type" => "http"}] = workflow.draft["steps"]
    assert workflow.template_key == "step.http"
  end

  describe "a template that does what the person may not (#318)" do
    @may_not "The person this runs as may not create a blog post."

    defp taken(conn, query) do
      {:ok, view, _html} = live(conn, @root <> "?template=url_to_draft" <> query)
      render_async(view)
      view
    end

    test "says so in its window and in the panel, to the one without the right only", ctx do
      MishkaAutomation.Test.BlogDesk.install!()
      may = ["admin:dashboard:automation:*", "admin:dashboard:blog:post"]
      box = "[data-testid=template-lacking]"

      for query <- ["&use=1", "&step=1"] do
        assert has_element?(taken(ctx.site_conn, query), box, @may_not)
        refute has_element?(taken(narrow_conn(ctx.site, may), query), box)
        refute has_element?(taken(ctx.conn, query <> "&site=" <> ctx.site.id), box)
      end

      refute has_element?(taken(ctx.site_conn, "&step=2"), box)
    end
  end

  describe "a question that takes a number" do
    @month "How much may it spend each month? (US dollars) From 1 to 500."
    @day "And at most each day? (US dollars) From 1 to 500."
    @wait "Hours the card waits for an answer. From 1 to 720."

    test "says from what to what before a person types, for a site admin and a master", ctx do
      MishkaAutomation.Test.BlogDesk.install!()

      for key <- ["url_to_draft", "ask_notes"],
          {conn, site} <- [{ctx.site_conn, ""}, {ctx.conn, "&site=#{ctx.site.id}"}] do
        {:ok, view, _html} = live(conn, @root <> "?template=#{key}&step=3" <> site)
        said = view |> render_async() |> unmarked()

        assert said =~ @month
        assert said =~ @day
        if key == "url_to_draft", do: assert(said =~ @wait)
        refute said =~ "This must be from"
      end
    end
  end

  describe "an answer the template refuses" do
    defp under?(view, field, sentence),
      do: has_element?(view, ~s|div:has(> [data-invalid] [name="form#{field}"])|, words(sentence))

    test "is said under its own question in a plain sentence, for a site admin and a master",
         ctx do
      MishkaAutomation.Test.BlogDesk.install!()

      for {conn, site} <- [{ctx.site_conn, ""}, {ctx.conn, "&site=#{ctx.site.id}"}] do
        {:ok, view, _html} = live(conn, @root <> "?template=url_to_draft&step=3" <> site)
        render_async(view)

        view
        |> element("[data-testid=template-questions] form")
        |> render_submit(%{
          "form" => %{
            "answers" => %{"approver" => "role:editor", "budget" => "abc", "day_limit" => "0.5"},
            "more" => %{"words" => "20"}
          }
        })

        assert under?(view, "[answers][day_limit]", "This must be from 1 to 500.")
        assert under?(view, "[answers][budget]", "This must be a whole number.")
        assert under?(view, "[more][words]", "This must be from 100 to 2,000.")
        refute unmarked(render(view)) =~ "day_limit:"
        refute unmarked(render(view)) =~ "The minimum number"
      end
    end

    # The one question the browser gives the focus to when the form `at` is refused.
    defp brought_to(view, at) do
      wrapper = view |> element(at) |> render() |> attribute("id")
      assert [["focus_first", %{"to" => to}]] = after_submit(view, wrapper <> "-wrapper")

      [question] =
        view |> render() |> LazyHTML.from_document() |> LazyHTML.query(to) |> Enum.to_list()

      question |> LazyHTML.query("[name]") |> LazyHTML.attribute("name") |> hd()
    end

    defp attribute(html, name) do
      [value | _inside] = html |> LazyHTML.from_fragment() |> LazyHTML.attribute(name)
      value
    end

    test "is brought into sight, the first of them, in the setup and in the Use window, for a site admin and a master",
         ctx do
      MishkaAutomation.Test.BlogDesk.install!()
      good = %{"approver" => "role:editor", "budget" => "20", "day_limit" => "5"}
      setup = "[data-testid=template-questions] form"
      window = "[data-testid=template-use-window] form[phx-submit=save]"

      # The second is wrong alone; in the setup it is one of "More options", which opens for it.
      late = %{"answers" => good, "more" => %{"words" => "x"}}
      later = %{"answers" => %{good | "day_limit" => "x"}}

      for {conn, site} <- [{ctx.site_conn, ""}, {ctx.conn, "&site=#{ctx.site.id}"}],
          {query, at, second, name} <- [
            {"step=3", setup, late, "form[more][words]"},
            {"use=1", window, later, "form[answers][day_limit]"}
          ] do
        {:ok, view, _html} = live(conn, @root <> "?template=url_to_draft&" <> query <> site)
        render_async(view)

        both = put_in(second, ["answers", "budget"], "x")
        view |> element(at) |> render_submit(%{"form" => both})
        assert brought_to(view, at) == "form[answers][budget]"

        view |> element(at) |> render_submit(%{"form" => second})
        assert brought_to(view, at) == name
      end
    end
  end

  describe "a reload" do
    @typed %{"address" => @public, "approver" => "role:publisher"}

    test "keeps what was typed in the setup's questions, until it is thrown away for another card",
         ctx do
      {view, _html} = open(ctx, "?template=watch_site&step=3")
      form = "[data-testid=template-questions] form"

      view
      |> element(form)
      |> render_change(%{"form" => %{"name" => "Shop watch", "answers" => @typed}})

      {view, _html} = open(ctx, "?template=watch_site&step=3")
      assert has_element?(view, ~s(#{form} input[name="form[name]"][value="Shop watch"]))

      assert has_element?(
               view,
               ~s(#{form} input[name="form[answers][address]"][value="#{@public}"])
             )

      other = narrow_conn(ctx.site, ["admin:dashboard:automation:*"])
      {theirs, _html} = open(%{ctx | site_conn: other}, "?template=watch_site&step=3")
      refute render(theirs) =~ "Shop watch"

      view |> element("[data-testid=template-card-call_after_approval]") |> render_click()
      render_submit(view, "question_confirm", %{})
      {view, _html} = open(ctx, "?template=watch_site&step=3")
      refute render(view) =~ "Shop watch"
    end

    test "keeps what was typed in the Use window, until the workflow is made", ctx do
      {view, _html} = open(ctx, "?template=watch_site&use=1")
      form = "[data-testid=template-use-window] form[phx-submit=save]"
      typed = %{"form" => %{"name" => "Shop watch", "answers" => @typed}}
      view |> element(form) |> render_change(typed)

      {view, _html} = open(ctx, "?template=watch_site&use=1")
      assert has_element?(view, ~s(#{form} input[name="form[name]"][value="Shop watch"]))

      assert has_element?(
               view,
               ~s(#{form} input[name="form[answers][address]"][value="#{@public}"])
             )

      view |> element(form) |> render_submit(typed)
      assert_redirect(view)

      {view, _html} = open(ctx, "?template=watch_site&use=1")
      refute render(view) =~ "Shop watch"
    end
  end

  describe "every option in the setup" do
    test "a project picked in Fill in stays when the name is typed before the pick is drawn",
         ctx do
      stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
      [first] = MishkaAutomation.list_projects!(actor: ctx.admin, tenant: ctx.site.id)
      other = create_project!(%{name: "Shop"}, actor: ctx.admin, tenant: ctx.site.id)
      {view, _html} = open(ctx, "?template=watch_site&step=3")
      form = "[data-testid=template-questions] form"

      assert has_element?(view, ~s(#{form} [name="form[project_id]"][value="#{first.id}"]))

      view
      |> element("[id^=search-select-template-answers][id$=-project_id]")
      |> render_hook("relation_select", %{
        "filter" => "project_id",
        "id" => other.id,
        "label" => "Shop"
      })

      view
      |> element(form)
      |> render_change(%{
        "_gervaz_picks" => "0",
        "_target" => ["form", "name"],
        "form" => %{"name" => "Shop watch", "project_id" => first.id}
      })

      assert has_element?(view, ~s(#{form} [name="form[project_id]"][value="#{other.id}"]))
      assert has_element?(view, ~s(#{form} input[name="form[name]"][value="Shop watch"]))

      view
      |> element(form)
      |> render_submit(%{
        "form" => %{"answers" => %{"address" => @public, "approver" => "role:editor"}}
      })

      view
      |> element("[data-testid=template-next]", "Run it once in the sandbox")
      |> render_click()

      drain()
      view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

      [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
      assert workflow.project_id == other.id
    end

    test "Fill in holds the name, the project and More options; each reaches the workflow", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
      admin = ctx.admin
      other = create_project!(%{name: "Shop"}, actor: admin, tenant: ctx.site.id)
      {view, _html} = open(ctx, "?template=watch_site&step=3")

      form = "[data-testid=template-questions] form"

      assert has_element?(
               view,
               ~s(#{form} input[name="form[name]"][value="Watch a site and tell a person"])
             )

      assert has_element?(view, ~s(#{form} [name="form[project_id]"]))
      assert unmarked(render(view)) =~ "More options"
      assert has_element?(view, ~s(#{form} [name="form[more][timezone]"]))
      assert has_element?(view, ~s(#{form} [name="form[answers][how_often]"]))

      view
      |> element("[id^=search-select-template-answers][id$=-project_id]")
      |> render_hook("relation_select", %{
        "filter" => "project_id",
        "id" => other.id,
        "label" => "Shop"
      })

      view
      |> element(form)
      |> render_submit(%{
        "form" => %{
          "name" => "Shop watch",
          "answers" => %{"address" => @public, "approver" => "role:editor", "how_often" => "hour"},
          "more" => %{"expect_status" => "200", "on_timeout" => "fail"}
        }
      })

      assert_patch(view, @root <> "?step=4&template=watch_site")

      view
      |> element("[data-testid=template-next]", "Run it once in the sandbox")
      |> render_click()

      drain()

      assert has_element?(
               view,
               "[data-testid=template-try-check] [data-testid=template-try-detail]",
               words("Status 200 in")
             )

      assert has_element?(
               view,
               "[data-testid=template-next-start]",
               words("starts on its own next at")
             )

      refute has_element?(view, "[data-testid=template-next-start]", "Etc/UTC")
      assert has_element?(view, "[data-testid=template-try-run]")

      view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

      [workflow] = MishkaAutomation.list_workflows!(actor: admin, tenant: ctx.site.id)
      assert unmarked(workflow.name) == "Shop watch"
      assert workflow.project_id == other.id
      assert [%{"settings" => %{"cron" => "0 * * * *"}}] = workflow.draft["triggers"]

      assert [
               %{"settings" => %{"expect_status" => [200]}},
               %{"settings" => %{"on_timeout" => "fail"}}
             ] =
               workflow.draft["steps"]
    end

    test "an answer changed after a try drops that try, so the old one is never kept", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
      {view, _html} = open(ctx, "?template=watch_site&step=3")
      form = "[data-testid=template-questions] form"

      view
      |> element(form)
      |> render_submit(%{
        "form" => %{"answers" => %{"address" => @public, "approver" => "role:editor"}}
      })

      view
      |> element("[data-testid=template-next]", "Run it once in the sandbox")
      |> render_click()

      drain()
      assert has_element?(view, "[data-testid=template-try-worked]")
      assert [_try] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)

      view |> element("[data-testid=template-back]") |> render_click()

      view
      |> element(form)
      |> render_change(%{"form" => %{"answers" => %{"address" => "https://93.184.215.15"}}})

      assert [] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)

      view
      |> element(form)
      |> render_submit(%{
        "form" => %{
          "answers" => %{"address" => "https://93.184.215.15", "approver" => "role:editor"}
        }
      })

      assert has_element?(view, "[data-testid=template-next]", "Run it once in the sandbox")
    end

    test "a try ends with its page, a master's too, and a created workflow stays", ctx do
      stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
      %{dropped: dropped} = MishkaAutomation.Template.Page.Try.events()
      ref = watch_telemetry([dropped])
      form = "[data-testid=template-questions] form"
      answers = %{"address" => @public, "approver" => "role:editor"}

      for conn <- [ctx.site_conn, ctx.conn] do
        tried = fn ->
          {view, _html} =
            open(%{site_conn: conn}, "?template=watch_site&step=3&site=#{ctx.site.id}")

          view |> element(form) |> render_submit(%{"form" => %{"answers" => answers}})
          view |> element("[data-testid=template-next]") |> render_click()
          view
        end

        # Left while its run is still queued, and once it has ended.
        for finish <- [fn -> :ok end, &drain/0] do
          view = tried.()
          finish.()

          link = "[data-testid=template-try-run][target=_blank]"
          assert has_element?(view, link, "Open the whole run in a new tab")

          assert [%{id: id}] =
                   Ash.read!(MishkaAutomation.Workflow, authorize?: false, tenant: ctx.site.id)

          GenServer.stop(view.pid)
          assert_receive {^dropped, ^ref, _none, %{workflow_id: ^id, template: "watch_site"}}
          assert [] = Ash.read!(MishkaAutomation.Workflow, authorize?: false, tenant: ctx.site.id)
          assert [] = Ash.read!(MishkaAutomation.Run, authorize?: false, tenant: ctx.site.id)
          drain()
        end

        before = Task.Supervisor.children(Template.Page.Try.tasks())
        view = tried.()

        besides =
          for pid <- Task.Supervisor.children(Template.Page.Try.tasks()) -- before,
              do: Process.monitor(pid)

        [%{id: id}] = Ash.read!(MishkaAutomation.Workflow, authorize?: false, tenant: ctx.site.id)
        drain()
        view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()
        # The page went to the editor; what watched it has looked and let the workflow be.
        for beside <- besides, do: assert_receive({:DOWN, ^beside, :process, _pid, :normal})

        assert [%{id: ^id, template_try: false} = kept] =
                 Ash.read!(MishkaAutomation.Workflow, authorize?: false, tenant: ctx.site.id)

        MishkaAutomation.Repo.query!("DELETE FROM mishka_automation_workflows WHERE id = $1", [
          Ecto.UUID.dump!(kept.id)
        ])
      end
    end

    test "the first button names the step it goes to", ctx do
      {view, _html} = open(ctx, "?template=watch_site")
      assert has_element?(view, "[data-testid=template-next]", "Next: fill in")

      {view, _html} = open(ctx, "?template=call_after_approval")
      assert has_element?(view, "[data-testid=template-next]", "Next: connect")
    end

    test "with no project the Pick step says to make one, and goes no further", ctx do
      MishkaAutomation.Repo.query!("DELETE FROM mishka_automation_projects")
      {view, _html} = open(ctx, "?template=watch_site")

      assert has_element?(view, "[data-testid=template-no-project]", "Make a project first")
      view |> element("[data-testid=template-next]") |> render_click()
      assert has_element?(view, "[data-testid=template-setup][data-step=\"1\"]")
    end

    test "the Pick step says what it does with the answers and that it has no model cost", ctx do
      {view, _html} = open(ctx, "?template=watch_site")

      assert has_element?(
               view,
               "[data-testid=template-describe]",
               words("Every 15 minutes it checks https://example.com")
             )

      assert has_element?(
               view,
               "[data-testid=template-cost]",
               words("No model cost, it has no AI step")
             )
    end
  end

  test "Try the not-well path runs the try again with its check answering unhealthy", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
    {view, _html} = open(ctx, "?template=watch_site&step=3")

    view
    |> element("[data-testid=template-questions] form")
    |> render_submit(%{
      "form" => %{"answers" => %{"address" => @public, "approver" => "role:editor"}}
    })

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()
    drain()
    assert has_element?(view, "[data-testid=template-try-tell]", words("not needed this time"))

    view |> element("[data-testid=template-try-not-well]") |> render_click()
    drain()

    assert has_element?(
             view,
             "[data-testid=template-try-check] [data-testid=template-try-detail]",
             words("Answered by its stand-in: unhealthy.")
           )

    assert has_element?(
             view,
             "[data-testid=template-try-tell] [data-testid=template-try-detail]",
             words("It would ask: Anyone in the project who is at least editor")
           )

    assert has_element?(view, "[data-testid=template-try-not-well-done]")
    refute has_element?(view, "[data-testid=template-try-not-well]")

    view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()
    assert [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    refute workflow.template_try
  end

  test "a try that ended with a warning still creates the workflow, and runs no second time",
       ctx do
    {view, _html} = open(ctx, "?template=check_issues&step=3")

    view
    |> element("[data-testid=template-questions] form")
    |> render_submit(%{
      "form" => %{"answers" => %{"repo" => "octo-org/site", "approver" => "role:editor"}}
    })

    view |> element("[data-testid=template-next]", "Run it once in the sandbox") |> render_click()
    drain()

    assert [%{warned: true, state: :succeeded} = run] =
             MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

    view |> element("[data-testid=template-next]", "Create the workflow") |> render_click()

    assert [workflow] = MishkaAutomation.list_workflows!(actor: ctx.admin, tenant: ctx.site.id)
    refute workflow.template_try

    assert [%{id: only}] = MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)
    assert only == run.id
  end
end
