# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.NotesSection do
  @moduledoc false
  use Phoenix.Component

  def call(%{page: "automation.settings", kind: :section, parts: parts} = data) do
    part = %{
      key: "test_extension.notes",
      label: "Notes",
      order: 10,
      render: {__MODULE__, :draw},
      count: {__MODULE__, :count}
    }

    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}

  def draw(assigns), do: ~H(<p data-testid="notes-section">Notes</p>)

  def count(_record), do: 2
end

defmodule MishkaAutomationWeb.SettingsPageTest do
  @moduledoc """
  The Settings page: its parts come from the page parts event and are picked from the address, a
  site's Automation is switched off with a reason and on again, and the site's limits are edited
  in place, checked, saved together, put back to their defaults and followed live.
  """
  # serve_localhost!/1 caches the master site for the whole node; the parts plugin rebuilds a
  # global event; the settings cache is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  import ExUnit.CaptureLog

  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.People
  alias MishkaAutomation.People.Holders
  alias MishkaAutomation.Settings.{Defaults, NoteModel, SecondModel}

  alias MishkaAutomation.Settings.SiteLimits

  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.{Hub, Leaving}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.Installer
  alias MishkaCmsCoreWeb.Live.Admin.PageParts

  defmodule LiveHook do
    @moduledoc false
    def call(data), do: {:reply, data}
  end

  defmodule OtherLiveHook do
    @moduledoc false
    def call(data), do: {:reply, data}
  end

  @before MishkaAutomation.Events.step_before_run()
  @path "/admin/dashboard/automation/settings"
  @limits @path <> "?section=limits"

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    conn = log_in(build_conn_for_host(), admin)
    %{admin: admin, site_conn: conn}
  end

  defp open(conn, path \\ @path <> "?section=limits") do
    {:ok, view, _html} = live(conn, path)
    render_async(view)
    view
  end

  defp hook_at(html, name) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(
      "[data-testid=settings-pipeline-before] [data-testid=settings-pipeline-hook]"
    )
    |> Enum.find_index(&(LazyHTML.text(&1) =~ name))
  end

  defp conn_of(ctx, :site_admin), do: ctx.site_conn

  defp conn_of(ctx, :master) do
    master = create_admin("master265@example.com")
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    log_in(build_conn_for_host(), master)
  end

  # The labels an open list of `ModelPick` shows; `pick` is its test id, not closed.
  defp choices(view, pick) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(pick <> "-choice]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  defp limits_form(view, typed), do: form(view, "#site-limits-0-form", typed)

  test "the menu's numbers are a skeleton first, and a failed read says so with Try again",
       ctx do
    {:ok, view, html} = live(ctx.conn, @path <> "?section=limits")
    assert html =~ "settings-menu-connections-count-loading"
    render_async(view)
    assert has_element?(view, "[data-testid=settings-menu-connections-count]")

    assert has_element?(
             view,
             ~s{[data-testid=settings-levels][href="/admin/dashboard/automation/trust"]},
             words("Levels and budgets")
           )

    ref = watch_telemetry([MishkaAutomationWeb.PageRead.failed_event()])
    rename!("mishka_automation_connections", "mishka_automation_connections_gone")

    log =
      capture_log(fn ->
        {:ok, failed, _html} = live(ctx.conn, @path <> "?section=limits")
        render_async(failed)
        send(self(), {:view, failed})
      end)

    assert_received {:view, failed}
    assert log =~ "could not read its counted"
    assert_received {_event, ^ref, %{count: 1}, %{part: :counted}}
    assert has_element?(failed, "[data-testid=settings-counts-error]", "could not be read")
    assert has_element?(failed, "[data-testid=settings-limits]")

    rename!("mishka_automation_connections_gone", "mishka_automation_connections")
    failed |> element("[data-testid=settings-counts-retry]") |> render_click()
    render_async(failed)

    refute has_element?(failed, "[data-testid=settings-counts-error]")
    assert has_element?(failed, "[data-testid=settings-menu-connections-count]")
  end

  # A table renamed inside the test's transaction: every read of it fails until it is named back,
  # and the rollback at the end of the test undoes both.
  defp rename!(from, to),
    do: Ecto.Adapters.SQL.query!(MishkaAutomation.Repo, "ALTER TABLE #{from} RENAME TO #{to}")

  test "the head says one scope: this site with a site, every site on All sites", ctx do
    site = open(ctx.site_conn, @path)
    assert has_element?(site, "[data-testid=settings-scope]", "Everything here is for this site.")

    all = open(ctx.conn, @path)
    assert has_element?(all, "[data-testid=settings-scope]", "for every site, until a site sets")
    refute render(all) =~ "for one site"
  end

  test "only the registered parts are in the menu; an unknown section opens the first", ctx do
    view = open(ctx.site_conn, @path <> "?section=nope")

    assert has_element?(view, "[data-testid=settings-menu-models][aria-selected=true]")
    count = ctx.site.id |> SiteLimits.rows() |> length() |> to_string()
    assert has_element?(view, "[data-testid=settings-menu-limits-count]", count)
    assert has_element?(view, "[data-testid=settings-models]")

    Installer.register!(MishkaAutomation.Test.NotesSection, PageParts.event())
    view = open(ctx.site_conn, @path <> "?section=test_extension.notes")

    assert has_element?(view, "[data-testid=notes-section]")
    assert has_element?(view, "[data-testid=settings-menu-test_extension\\.notes-count]", "2")

    view |> element("[data-testid=settings-menu-limits]") |> render_click()
    assert_patch(view, @path <> "?section=limits")
    assert has_element?(view, "[data-testid=settings-limits]")
  end

  test "Models and providers draws every kind as a card, connected or not, and marks its samples",
       ctx do
    model_provider!("openai", ~w(gpt-5.5), actor: ctx.admin, tenant: ctx.site.id)
    view = open(ctx.site_conn, @path <> "?section=models")

    assert has_element?(view, "[data-testid=settings-provider-openai]", "Connected")

    for {kind, name, state} <- [
          {"anthropic", "Anthropic", "Add a key"},
          {"google", "Google", "Add a key"},
          {"local", "A model on your server", "Add an address"}
        ] do
      card = "[data-testid=settings-provider-#{kind}]"
      assert has_element?(view, card, name)
      assert has_element?(view, card, state)

      assert has_element?(
               view,
               card <> ~s([href="/admin/dashboard/automation/settings/providers/#{kind}"])
             )
    end

    refute has_element?(view, "[data-testid=settings-provider-openai_compatible]")
    refute has_element?(view, "[data-testid=settings-models-none]")

    refute has_element?(view, "[data-testid=settings-jobs-calls-sample]")
    refute has_element?(view, "[data-testid=settings-model-fact-sample]")
    assert has_element?(view, "[data-testid=settings-job-default-calls]", "0")

    for title <- [
          "No provider was tested yet",
          "Prompt cache hits: none yet",
          "No refusal this week"
        ] do
      assert has_element?(view, "[data-testid=settings-model-fact]", title)
    end
  end

  test "the note on the conformance test names who did not pass, with a row for each provider",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    passed = %{"outcome" => "passed", "tested" => 1, "passed" => 1}
    refused = %{"outcome" => "stopped", "tested" => 0, "passed" => 0}

    for {kind, last, day} <- [
          {"anthropic", passed, "2026-12-21"},
          {"google", Map.put(refused, "sentence", "The provider refused the key."), "2026-12-22"}
        ] do
      %{provider: provider} = model_provider!(kind, [], opts)
      last = Map.put(last, "ended_at", day <> "T09:00:00.000000Z")
      Ash.Seed.update!(provider, %{last_test: last}, tenant: ctx.site.id)
    end

    for who <- [:site_admin, :master] do
      view = open(conn_of(ctx, who), @path <> "?section=models")
      note = "[data-testid=settings-model-fact][phx-value-index='0']"
      assert has_element?(view, note, words("The provider test: Google did not pass"))

      view |> element(note) |> render_click()
      settled(view)

      drawer =
        view |> element("[data-testid=settings-model-fact-drawer]") |> render() |> unmarked()

      assert drawer =~ "Dec 21, 1 of 1 model passed"
      assert drawer =~ "Dec 22: The provider refused the key."
    end
  end

  test "Models and providers: the jobs' calls today, the cache and the refusals are the usage rows, in one query, live",
       ctx do
    today = MishkaAutomation.Spend.today(ctx.site.id)
    common = [provider: "anthropic", model: "claude-opus-5-5", day: today]
    usage!(ctx.site, common ++ [job: "default", tokens_in: 300, cache_read: 100])
    usage!(ctx.site, common ++ [job: "default", refused: true, fell_back: true])
    usage!(ctx.site, common ++ [job: "writing", day: Date.add(today, -1)])
    usage!(create_site!(), common ++ [job: "default", refused: true])

    {numbers, sources} =
      MishkaAutomation.Test.Case.queries(fn ->
        MishkaAutomation.Spend.Page.models(ctx.site.id, ~w(default writing), ctx.admin)
      end)

    assert Enum.count(sources, &(&1 == "mishka_automation_usages")) == 1
    assert numbers.job_calls == %{"default" => 2, "writing" => 0}

    assert {numbers.refused, numbers.fell_back, numbers.cache_read, numbers.input} ==
             {1, 1, 100, 400}

    view = open(ctx.site_conn, @path <> "?section=models")
    render_async(view)
    assert has_element?(view, "[data-testid=settings-job-default-calls]", "2")
    assert has_element?(view, "[data-testid=settings-model-fact]", words("Prompt cache hits 25%"))

    assert has_element?(
             view,
             "[data-testid=settings-model-fact]",
             words("1 refusal this week, 1 fell back")
           )

    usage!(ctx.site, common ++ [job: "default"])
    settled(view)
    assert has_element?(view, "[data-testid=settings-job-default-calls]", "3")
  end

  test "Models and providers: with no model a job may take, the hint says why and links to Test it",
       ctx do
    view = open(ctx.site_conn, @path <> "?section=models")

    assert has_element?(
             view,
             "[data-testid=settings-jobs-no-model]",
             "No provider is connected yet"
           )

    %{provider: provider} = model_provider!("openai", [], actor: ctx.admin, tenant: ctx.site.id)

    view = open(ctx.site_conn, @path <> "?section=models")

    assert has_element?(
             view,
             "[data-testid=settings-jobs-test-it]" <>
               ~s([href="#{MishkaAutomationWeb.Routes.provider_path(provider.slug)}"]),
             "Test it"
           )
  end

  test "a job's model turned off stays its chosen value, and saving another job leaves it as it is",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: models} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5 claude-haiku-5-5), opts)

    %{"claude-opus-5-5" => opus, "claude-sonnet-5-5" => sonnet, "claude-haiku-5-5" => haiku} =
      models

    {:ok, 2} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => sonnet.id, "effort" => "2", "fallback" => opus.id},
        "judge" => %{"model" => haiku.id, "effort" => "2", "fallback" => "stop"}
      })

    provider = MishkaAutomation.Settings.Providers.find(ctx.site.id, "anthropic")

    {:ok, _off} =
      MishkaAutomation.Settings.Providers.switch_model(
        ctx.admin,
        provider,
        "claude-opus-5-5",
        false
      )

    view = open(ctx.site_conn, @path <> "?section=models")
    fallback = "[data-testid=settings-job-default-fallback]"

    assert has_element?(
             view,
             fallback <> ~s( option[value="#{opus.id}"][selected]),
             words("claude-opus-5-5 (off)")
           )

    refute has_element?(
             view,
             "[data-testid=settings-job-judge-model]" <> ~s( option[value="#{opus.id}"])
           )

    view
    |> form("#site-jobs-0-form", %{"form" => %{"jobs" => %{"judge" => %{"effort" => "3"}}}})
    |> render_submit()

    text = unmarked(render(settled(view)))
    assert text =~ "The jobs are saved."
    refute text =~ "never falls back"
    refute text =~ "cannot take a job"

    jobs = MishkaAutomation.list_model_jobs!(opts) |> Map.new(&{&1.job, &1})
    assert {jobs["default"].model_id, jobs["default"].fallback_id} == {sonnet.id, opus.id}
    assert {jobs["judge"].model_id, jobs["judge"].effort} == {haiku.id, :high}
  end

  test "a job left on a model that did not pass Safety says what that stops, with the way there, until another is picked",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus, "claude-haiku-5-5" => haiku}} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-haiku-5-5), opts)

    {:ok, 2} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => haiku.id, "effort" => "2", "fallback" => opus.id},
        "judge" => %{"model" => haiku.id, "effort" => "2", "fallback" => "stop"}
      })

    :ok = Safety.keep([opus.id], ctx.site.id, {:failed, "A tool is held"})

    view = open(ctx.site_conn, @path <> "?section=models")
    said = "[data-testid=settings-job-default-unsafe]"

    line = view |> element(said) |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()
    assert unmarked(line) =~ "Left out: did not pass Safety."
    assert unmarked(line) =~ ~s(did not pass Safety: the example "A tool is held" failed.)
    assert unmarked(line) =~ "The job has no second model until it passes"
    assert has_element?(view, said <> " a[href*='safety']", "Try Safety again")
    refute has_element?(view, "[data-testid=settings-job-judge-unsafe]")

    # The model of a job that is asked first stops the publish instead.
    :ok = Safety.keep([haiku.id], ctx.site.id, {:failed, "A tool is held"})
    judge = "[data-testid=settings-job-judge-unsafe]"
    view = open(ctx.site_conn, @path <> "?section=models")
    assert has_element?(view, judge, "Nobody publishes a workflow whose step asks this job until")
    assert has_element?(view, judge <> " a[href*='safety']", "Open Safety")
    :ok = Safety.keep([haiku.id], ctx.site.id, :passed)
    view = open(ctx.site_conn, @path <> "?section=models")

    typed = %{"form" => %{"jobs" => %{"default" => %{"fallback" => "stop"}}}}
    view |> form("#site-jobs-0-form", typed) |> render_change()
    refute has_element?(view, said)
  end

  test "a site says under its jobs what a second model that failed Safety stops, kept with Save the jobs",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus, "claude-haiku-5-5" => haiku}} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-haiku-5-5), opts)

    {:ok, 1} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => haiku.id, "effort" => "2", "fallback" => opus.id}
      })

    :ok = Safety.keep([opus.id], ctx.site.id, {:failed, "A tool is held"})
    view = open(ctx.site_conn, @path <> "?section=models")
    form = "#site-jobs-0-form"
    assert has_element?(view, form, "When a job's second model did not pass Safety")
    assert has_element?(view, form <> " option[selected]", "Leave it out and tell me")

    view |> form(form, %{"form" => %{"second" => "stop"}}) |> render_change()
    view |> form(form) |> render_submit()
    render_async(view)

    assert SecondModel.stops?(ctx.site.id)
    refute SecondModel.stops?(create_site!().id)
    said = "[data-testid=settings-job-default-unsafe]"
    view = open(ctx.site_conn, @path <> "?section=models")
    assert has_element?(view, said, "No workflow whose step asks this job is published until")

    assert has_element?(
             view,
             form <> " option[selected]",
             "Stop publishing until it is replaced"
           )
  end

  test "a site keeps the notes of what changed to their job's model, with Save the jobs", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    model_provider!("anthropic", ~w(claude-opus-5-5 claude-haiku-5-5), opts)
    view = open(ctx.site_conn, @path <> "?section=models")
    form = "#site-jobs-0-form"
    assert has_element?(view, form <> " [data-testid=settings-job-what_changed-model]")
    assert has_element?(view, form, "Always this model for \"What changed\"")
    assert has_element?(view, form, "People cannot pick another one when they publish.")
    refute NoteModel.always?(ctx.site.id)

    view |> form(form, %{"form" => %{"always" => "true"}}) |> render_change()
    assert has_element?(view, "[data-testid=settings-jobs-dirty]")
    view |> form(form) |> render_submit()
    render_async(view)

    assert NoteModel.always?(ctx.site.id)
    refute NoteModel.always?(create_site!().id)
    refute SecondModel.stops?(ctx.site.id)

    view = open(ctx.site_conn, @path <> "?section=models")
    view |> form(form, %{"form" => %{"always" => "false"}}) |> render_change()
    view |> form(form) |> render_submit()
    render_async(view)
    refute NoteModel.always?(ctx.site.id)
  end

  test "a job put back as it was has no change to save, and Save is in sight from every row",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus}} =
      model_provider!("anthropic", ~w(claude-opus-5-5), opts)

    {:ok, 1} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => opus.id, "effort" => "2", "fallback" => "stop"}
      })

    view = open(ctx.site_conn, @path <> "?section=models")
    changes = "[data-testid=settings-jobs-dirty]"

    pick = fn job, row ->
      view
      |> form("#site-jobs-0-form", %{"form" => %{"jobs" => %{job => row}}})
      |> render_change()

      settled(view)
      has_element?(view, changes)
    end

    assert pick.("default", %{"effort" => "4"})
    refute pick.("default", %{"effort" => "2"})
    assert pick.("default", %{"model" => ""})
    refute pick.("default", %{"model" => opus.id})
    # A job that has no model yet.
    assert pick.("writing", %{"model" => opus.id})
    refute pick.("writing", %{"model" => ""})

    # Under the rows, stuck to the foot of the screen.
    assert pick.("default", %{"effort" => "4"})
    assert has_element?(view, changes <> ".sticky [data-testid=settings-jobs-save]")
  end

  test "a job is cleared with No model, which says that its steps stop until then", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus}} =
      model_provider!("anthropic", ~w(claude-opus-5-5), opts)

    default = "[data-testid=settings-job-default-model]"
    cleared = "[data-testid=settings-job-default-cleared]"

    {:ok, 1} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => opus.id, "effort" => "2", "fallback" => "stop"}
      })

    view = open(ctx.site_conn, @path <> "?section=models")
    assert has_element?(view, default <> " option[value='']", "No model")
    refute has_element?(view, cleared)

    typed = %{"form" => %{"jobs" => %{"default" => %{"model" => ""}}}}
    view |> form("#site-jobs-0-form", typed) |> render_change()
    assert has_element?(view, cleared, "steps with this job stop until it has a model again")

    view |> form("#site-jobs-0-form", typed) |> render_submit()
    assert unmarked(render(settled(view))) =~ "The jobs are saved."
    assert has_element?(view, default <> " option[value=''][selected]", "Pick a model")
    assert MishkaAutomation.list_model_jobs!(opts) == []
  end

  for person <- [:site_admin, :master] do
    test "as a #{person}: the effort and the fallback of a job wait for its model, and the row says so",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      %{models: %{"claude-opus-5-5" => opus}} =
        model_provider!("anthropic", ~w(claude-opus-5-5), opts)

      view = ctx |> conn_of(unquote(person)) |> open(@path <> "?section=models")
      first = "[data-testid=settings-job-writing-model-first]"
      effort = "[data-testid=settings-job-writing-effort-4]"
      fallback = "[data-testid=settings-job-writing-fallback]"

      assert has_element?(view, first, "Pick a model first.")
      assert has_element?(view, effort <> "[disabled]")
      assert has_element?(view, fallback <> "[disabled]")

      picked = %{"form" => %{"jobs" => %{"writing" => %{"model" => opus.id}}}}
      view |> form("#site-jobs-0-form", picked) |> render_change()
      refute has_element?(view, first)
      refute has_element?(view, effort <> "[disabled]")
      refute has_element?(view, fallback <> "[disabled]")

      view
      |> form("#site-jobs-0-form", %{"form" => %{"jobs" => %{"writing" => %{"effort" => "4"}}}})
      |> render_submit()

      assert unmarked(render(settled(view))) =~ "The jobs are saved."
      assert [%{job: "writing", effort: :max}] = MishkaAutomation.list_model_jobs!(opts)
    end
  end

  test "a job given a model alone keeps the effort its row showed", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus}} =
      model_provider!("anthropic", ~w(claude-opus-5-5), opts)

    efforts = fn ->
      ctx.site.id
      |> MishkaAutomation.Settings.Providers.jobs([])
      |> Map.new(&{&1.id, &1.effort})
    end

    shown = efforts.()
    # The judge needs a model of its own.
    typed =
      for {job, _effort} <- shown, job != "judge", into: %{}, do: {job, %{"model" => opus.id}}

    assert {:ok, _count} =
             MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, typed)

    assert efforts.() == shown
  end

  for person <- [:site_admin, :master] do
    test "as a #{person}: with more than 20 models a job's model and fallback are searched and paged",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      %{provider: gateway} = model_provider!("anthropic", [], opts)

      models =
        for n <- 1..45, into: %{} do
          model =
            opts
            |> Keyword.merge(
              provider_id: gateway.id,
              model_id: "gateway-model-#{n}",
              added_by_hand?: true
            )
            |> MishkaAutomation.Dev.Generator.model()
            |> MishkaAutomation.Dev.Generator.generate()
            |> MishkaAutomation.Dev.Generator.conformed()

          {model.model_id, model}
        end

      view = ctx |> conn_of(unquote(person)) |> open(@path <> "?section=models")
      pick = "[data-testid=settings-job-default-model"
      refute has_element?(view, "#site-jobs-0-form-wrapper select[name^='form[jobs]']")
      assert has_element?(view, pick <> "]", "Pick a model")

      view |> element(pick <> "]") |> render_click()
      # "Pick a model" and the first page.
      assert length(choices(view, pick)) == 21
      refute "gateway-model-44" in choices(view, pick)
      view |> element(pick <> "-more]") |> render_click()
      assert length(choices(view, pick)) == 41

      search = element(view, pick <> "-search] input")

      {_html, sources} =
        MishkaAutomation.Test.Memory.queries_anywhere(fn ->
          render_keyup(search, %{"value" => "MODEL-44"})
        end)

      assert sources == []
      assert choices(view, pick) == ["gateway-model-44"]
      # Searching is no change to save, and the box is outside the form, so Enter saves nothing.
      refute has_element?(view, "[data-testid=settings-jobs-dirty]")
      assert has_element?(view, pick <> "-search] input[form='']:not([name])")

      picked = models["gateway-model-44"].id
      spare = models["gateway-model-45"].id

      view
      |> form("#site-jobs-0-form", %{"form" => %{"jobs" => %{"default" => %{"model" => picked}}}})
      |> render_change(%{"_target" => ["form", "jobs", "default", "model"]})

      settled(view)
      assert has_element?(view, "[data-testid=settings-jobs-dirty]")
      assert has_element?(view, pick <> "][data-value='#{picked}']", "gateway-model-44")

      render_keyup(search, %{"value" => "gpt"})
      assert has_element?(view, pick <> "-none]", "No model matches")
      assert has_element?(view, pick <> "][data-value='#{picked}']")
      view |> element(pick <> "]") |> render_click()
      refute has_element?(view, pick <> "-search]")

      fallback = "[data-testid=settings-job-default-fallback"
      view |> element(fallback <> "]") |> render_click()
      view |> element(fallback <> "-search] input") |> render_keyup(%{"value" => "model-45"})

      # The model chosen is posted by its closed list.
      view
      |> form("#site-jobs-0-form", %{
        "form" => %{"jobs" => %{"default" => %{"fallback" => spare}}}
      })
      |> render_submit()

      assert unmarked(render(settled(view))) =~ "The jobs are saved."

      assert [%{job: "default", model_id: ^picked, fallback_id: ^spare}] =
               MishkaAutomation.list_model_jobs!(opts)
    end
  end

  test "on a phone each job is one column, every choice with its label, in no wider box", ctx do
    view = open(ctx.site_conn, @path <> "?section=models")
    writing = "[data-testid=settings-job-writing]"

    [row] =
      view
      |> element(writing)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("class")

    assert row =~ "@max-[479px]:grid-cols-1"
    refute has_element?(view, "[class*='min-w-[640px]']")

    for label <- ["Model", "Effort", "If it refuses or fails", "Calls today"],
        do: assert(has_element?(view, writing <> " span", words(label)))
  end

  test "a job somebody else set meanwhile stays, and one both set asks first", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus, "claude-sonnet-5-5" => sonnet}} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)

    set = &%{"model" => &1.id, "effort" => &2, "fallback" => "stop"}
    providers = MishkaAutomation.Settings.Providers

    {:ok, 2} =
      providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => set.(sonnet, "2"),
        "writing" => set.(opus, "2")
      })

    view = open(ctx.site_conn, @path <> "?section=models")
    typed = %{"form" => %{"jobs" => %{"default" => %{"effort" => "3"}}}}
    view |> form("#site-jobs-0-form", typed) |> render_change()

    {:ok, 2} =
      providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => set.(sonnet, "4"),
        "writing" => set.(opus, "1")
      })

    settled(view)
    view |> form("#site-jobs-0-form", typed) |> render_submit()
    said = unmarked(render(settled(view)))
    assert said =~ "Somebody changed this meanwhile. Save again to keep yours."
    refute said =~ "The jobs were not saved."
    assert has_element?(view, "[data-testid=settings-job-default][data-refused]")

    efforts = fn -> Map.new(providers.jobs(ctx.site.id, []), &{&1.id, &1.effort}) end
    assert %{"default" => 4, "writing" => 1} = efforts.()

    view |> form("#site-jobs-0-form", %{}) |> render_submit()
    assert unmarked(render(settled(view))) =~ "The jobs are saved."
    assert %{"default" => 3, "writing" => 1} = efforts.()
  end

  test "a refused save says the job and the model in a toast, and moves to that row", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    %{models: %{"claude-opus-5-5" => opus, "claude-sonnet-5-5" => sonnet}} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)

    {:ok, 2} =
      MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, %{
        "default" => %{"model" => sonnet.id, "effort" => "2", "fallback" => "stop"},
        "writing" => %{"model" => opus.id, "effort" => "2", "fallback" => "stop"}
      })

    {:ok, _off} =
      MishkaAutomation.Settings.Providers.switch_model(
        ctx.admin,
        MishkaAutomation.Settings.Providers.find(ctx.site.id, "anthropic"),
        "claude-opus-5-5",
        false
      )

    view = open(ctx.site_conn, @path <> "?section=models")

    view
    |> form("#site-jobs-0-form", %{
      "form" => %{"jobs" => %{"default" => %{"effort" => "3"}, "writing" => %{"effort" => "3"}}}
    })
    |> render_submit()

    text = unmarked(render(settled(view)))
    refute text =~ "The jobs are saved."

    assert text =~
             "The jobs were not saved. Writing with claude-opus-5-5 (off): " <>
               "Claude Opus 5.5 is turned off, so it cannot take a job."

    assert has_element?(view, "[data-testid=settings-job-writing][data-refused]")
    refute has_element?(view, "[data-testid=settings-job-default][data-refused]")

    assert has_element?(
             view,
             "[data-testid=settings-jobs-refused]",
             words("Writing: Claude Opus 5.5 is turned off, so it cannot take a job.")
           )

    assert [["focus_first", %{"to" => "#site-jobs-0-form-wrapper [data-refused]"}]] =
             after_submit(view, "site-jobs-0-form-wrapper")

    assert MishkaAutomation.list_model_jobs!(opts) |> Enum.map(& &1.effort) |> Enum.uniq() ==
             [:medium]
  end

  test "a site with no provider row still lists the kinds it can connect", ctx do
    view = open(ctx.site_conn, @path <> "?section=models")

    assert has_element?(view, "[data-testid=settings-provider-anthropic]", "Add a key")
    assert has_element?(view, "[data-testid=settings-provider-openai]", "Add a key")
    refute has_element?(view, "[data-testid=settings-models-none]")
  end

  test "the address above a connection's page opens the Connections part", ctx do
    assert {:error, {:redirect, %{to: to}}} = live(ctx.site_conn, @path <> "/connections")
    assert to == MishkaAutomationWeb.Routes.settings_path("connections")

    assert ctx.site_conn |> get(@path <> "/connections") |> redirected_to() == to
  end

  test "each part is drawn with an id of its own, so switching parts back and forth swaps them",
       ctx do
    view = open(ctx.site_conn, @path <> "?section=who")
    assert has_element?(view, "#settings-section-who")

    for {key, testid} <- [{"limits", "settings-limits"}, {"who", "settings-who"}] do
      view |> element("[data-testid=settings-menu-#{key}]") |> render_click()
      assert has_element?(view, "#settings-section-#{key} [data-testid=#{testid}]")
      assert [_one] = view |> render() |> String.split(~s(id="settings-section-)) |> tl()
    end
  end

  test "the cards of a section stand side by side only where the section itself is wide", ctx do
    for {section, cards} <- [
          {"limits", "[data-role=automation-limit-rows]"},
          {"plugins", ":has(> [data-testid=settings-plugin-mishka_automation_budget])"},
          {"pipeline", ":has(> [data-testid=settings-pipeline-step])"},
          {"who", ":has(> [data-testid=settings-permission-bots])"}
        ] do
      view = open(ctx.site_conn, @path <> "?section=" <> section)
      grid = "[class='@container'] > .grid" <> cards
      assert has_element?(view, grid), "The cards of #{section} follow the window's width"

      [_grid] =
        classes =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(grid)
        |> LazyHTML.attribute("class")

      refute Enum.any?(classes, &(&1 =~ ~r/ (sm|md|lg|xl):grid-cols/))
    end
  end

  describe "the switch" do
    test "off with a reason: the band says who and why, and Undo turns it on again", ctx do
      view = open(ctx.site_conn)
      refute has_element?(view, "[data-testid=settings-off-band]")

      view |> element("[data-testid=settings-switch]") |> render_click()
      assert unmarked(render(view)) =~ "Switch Automation off on localhost?"

      render_submit(view, "question_confirm", %{"reason" => ""})
      assert unmarked(render(view)) =~ "Please say why, in a few words."
      assert Switch.on?(ctx.site.id)

      render_submit(view, "question_confirm", %{"reason" => "Moving the shop"})

      refute Switch.on?(ctx.site.id)

      assert has_element?(
               view,
               "[data-testid=settings-off-band]",
               words("Automation is off on localhost")
             )

      assert has_element?(view, "[data-testid=settings-off-why]", words("Moving the shop"))
      assert has_element?(view, "[data-testid=settings-switch][aria-checked=false]")

      send(view.pid, {:toast_undo, {:switch_on, ctx.site.id}})
      refute has_element?(view, "[data-testid=settings-off-band]")
      assert Switch.on?(ctx.site.id)
    end

    test "Run now on a site switched off is refused with the sentence, and starts nothing", ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      project = create_project!(%{name: "Ops"}, opts)

      draft = %{
        "meta" => %{"name" => "Digest"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "wait",
            "group" => "main",
            "type" => "delay",
            "name" => "Wait",
            "settings" => %{"seconds" => 1}
          }
        ]
      }

      %{project_id: project.id, draft: draft}
      |> published_workflow!(opts)

      {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "Moving")

      view = open(ctx.site_conn, "/admin/dashboard/automation/workflows")
      settled(view)
      view |> element("[data-testid=workflow-row] button[title='Run now']") |> render_click()
      render_click(view, "window_opened", %{"id" => "run-window"})

      html =
        view |> form("[id^=run-form] form", %{"form" => %{"reason" => "Go"}}) |> render_submit()

      assert html =~ "Automation is switched off on this site"
      assert MishkaAutomation.list_runs!(opts) == []
    end

    test "a switch turned in another window shows at once", ctx do
      view = open(ctx.site_conn)
      {:ok, _why} = Switch.off(ctx.admin, ctx.site.id, "Elsewhere")

      assert has_element?(view, "[data-testid=settings-off-band]")

      view |> element("[data-testid=settings-on-again]") |> render_click()
      refute has_element?(view, "[data-testid=settings-off-band]")
    end

    test "a master on All sites edits every site's limits and has no switch", ctx do
      view = open(ctx.conn, @limits)

      refute has_element?(view, "[data-testid=settings-switch]")
      assert render(view) =~ "Pick a site to set its own and to switch its Automation off."
      assert has_element?(view, "[data-testid=settings-limits-every-site]")
      assert has_element?(view, "[data-testid=settings-site-picker] [role=combobox]")
    end

    test "a master on All sites is told to pick a site in the top bar for a site's signals, and an empty Connections list says how to add one",
         ctx do
      triggers = open(ctx.conn, @path <> "?section=triggers")

      assert has_element?(
               triggers,
               "[data-testid=settings-signals-empty]",
               "Pick a site in the top bar to see its signals."
             )

      connections = open(ctx.conn, @path <> "?section=connections")
      render_async(connections)

      assert has_element?(
               connections,
               "[data-testid=settings-connections] [data-testid=connections-empty]",
               "New connection makes the first one."
             )

      assert has_element?(connections, "[data-testid=settings-connections-new]")
    end

    test "a master on All sites has every site's connections counted beside Connections", ctx do
      shop = create_site!(name: "shop", host: "shop.localhost", active: true)
      keeper = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: shop.id)

      for {name, actor, site_id} <- [
            {"Help desk", ctx.admin, ctx.site.id},
            {"Shop API", keeper, shop.id}
          ] do
        MishkaAutomation.create_connection!(
          %{name: name, kind: "webhook_secret", secret: "wh-7d1e-secret-for-the-count"},
          actor: actor,
          tenant: site_id
        )
      end

      assert has_element?(
               open(ctx.conn, @path),
               "[data-testid=settings-menu-connections-count]",
               "2"
             )

      assert has_element?(
               open(ctx.site_conn, @path),
               "[data-testid=settings-menu-connections-count]",
               "1"
             )
    end

    test "a master on All sites is asked to turn a plugin off for every site, not this one",
         ctx do
      :ok =
        plug_in(
          MishkaAutomation.Settings.Channels.event(),
          MishkaAutomation.Test.Hooks.Channels,
          %{extension: :test_chat}
        )

      plugin = MishkaAutomation.Settings.Installed.fetch("test_chat", nil)

      switch = "[data-testid=settings-plugin-#{plugin.id}-switch]"

      view = open(ctx.conn, @path <> "?section=plugins")
      view |> element(switch) |> render_click()

      assert unmarked(render(settled(view))) =~
               "Turn off &quot;#{plugin.title}&quot; for every site?"

      view = open(ctx.site_conn, @path <> "?section=plugins")
      view |> element(switch) |> render_click()

      assert unmarked(render(settled(view))) =~
               "Turn off &quot;#{plugin.title}&quot; for this site?"
    end

    for person <- [:master, :site_admin] do
      @person person
      test "as a #{person}: Plugins and Pipeline follow the installer and another person's changes",
           ctx do
        conn = conn_of(ctx, @person)
        plugins = open(conn, @path <> "?section=plugins")
        pipeline = open(conn, @path <> "?section=pipeline")
        card = "[data-testid=settings-plugin-live_hook_test]"
        hook = "[data-testid=settings-pipeline-hook]"
        dot = "[data-testid=settings-pipeline-flip][aria-pressed=true]"
        name = MishkaAutomation.Settings.Installed.hook_name(LiveHook)
        refute has_element?(plugins, card)
        refute has_element?(pipeline, hook, name)

        :ok = plug_in(@before, LiveHook, %{extension: :live_hook_test, priority: 100})
        settled(plugins)
        settled(pipeline)
        assert has_element?(plugins, card)
        assert has_element?(pipeline, hook, name)
        assert has_element?(pipeline, hook <> ":has(" <> dot <> ")", name)
        assert has_element?(pipeline, hook, "Live Hook Test")

        {:ok, _off} =
          MishkaAutomation.Settings.Installed.set(
            ctx.admin,
            ctx.site.id,
            "live_hook_test",
            false,
            "Not now"
          )

        settled(plugins)
        settled(pipeline)
        assert has_element?(plugins, card <> " [aria-pressed=false]")
        assert has_element?(pipeline, hook, name)
        refute has_element?(pipeline, hook <> ":has(" <> dot <> ")", name)

        {:ok, _removed} = MishkaInstaller.Event.Event.unregister(:name, LiveHook, false)
        settled(plugins)
        settled(pipeline)
        refute has_element?(plugins, card)
        refute has_element?(pipeline, hook, name)
      end
    end

    test "an order not saved yet keeps what was moved while a hook comes and goes", ctx do
      :ok = plug_in(@before, LiveHook, %{extension: :live_hook_test, priority: 90})
      view = open(ctx.site_conn, @path <> "?section=pipeline")
      flip = "[data-testid=settings-pipeline-before] [data-testid=settings-pipeline-flip]"
      dirty = "[data-testid=settings-pipeline-dirty]"
      name = MishkaAutomation.Settings.Installed.hook_name(LiveHook)
      other = MishkaAutomation.Settings.Installed.hook_name(OtherLiveHook)
      hook = "[data-testid=settings-pipeline-hook]"
      on = hook <> ":has([data-testid=settings-pipeline-flip][aria-pressed=true])"

      at = view |> render() |> hook_at(name)
      view |> element(flip <> "[phx-value-at='#{at}']") |> render_click()
      assert has_element?(view, dirty, "Order not saved")
      refute has_element?(view, on, name)

      :ok = plug_in(@before, OtherLiveHook, %{extension: :other_live_hook_test, priority: 100})
      settled(view)
      assert has_element?(view, on, other)
      refute has_element?(view, on, name)
      assert has_element?(view, dirty)

      {:ok, _removed} = MishkaInstaller.Event.Event.unregister(:name, LiveHook, false)
      settled(view)
      refute has_element?(view, hook, name)
      refute has_element?(view, dirty), "Nothing the person moved is left"
    end

    test "Budget is switched off for the site, and for every site by a master", ctx do
      card = "[data-testid=settings-plugin-mishka_automation_budget]"
      key = MishkaAutomation.Settings.Installed.off_key()
      on_exit(fn -> MishkaCmsCore.Settings.put(key, nil) end)

      for {conn, site_id, whose, asks, off} <- [
            {ctx.site_conn, ctx.site.id, "for this site?",
             "holds this site&#39;s model calls while it is off",
             "Off: this site's calls are not held by its budgets."},
            {ctx.conn, nil, "for every site?", "holds any site&#39;s model calls while it is off",
             "Off: no site's calls are held by its budgets."}
          ] do
        view = open(conn, @path <> "?section=plugins")
        refute has_element?(view, card, off)
        view |> element(card <> " [data-testid$=-switch]") |> render_click()
        html = unmarked(render(settled(view)))
        assert html =~ "Turn off &quot;Budget&quot; " <> whose
        assert html =~ asks
        assert html =~ "What each call costs is still counted."
        refute html =~ "They show &quot;missing step type&quot;"

        render_click(view, "question_confirm", %{})
        settled(view)
        assert has_element?(view, card, off)
        refute MishkaAutomation.Settings.Installed.budget_on?(site_id)
      end
    end

    test "a master picks the site in a combobox of the sites, All sites first", ctx do
      view = open(ctx.conn, @limits)
      picker = "[id^=search-select-settings-site-form][id$=-site_id]"

      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "site_id"})

      options =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#{picker} [role=option]")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert unmarked(hd(options)) == "All sites"
      assert ctx.site.name in options

      view
      |> element(picker)
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      {path, flash} = assert_redirect(view)
      assert path == @limits
      assert unmarked(flash["info"]) == "These are the settings of #{ctx.site.name} now."
    end

    test "a site admin is given no site picker", ctx do
      view = open(ctx.site_conn, @limits)
      refute has_element?(view, "[data-testid=settings-site-picker]")
    end
  end

  describe "script languages" do
    @scripts @path <> "?section=scripts"
    @elixir_sites "automation.scripts.elixir.sites"

    setup do
      on_exit(fn -> MishkaCmsCore.Settings.put(@elixir_sites, []) end)
      :ok
    end

    test "a master picks the sites that may write Elixir by name, and saves them", ctx do
      MishkaCmsCore.Settings.put(@elixir_sites, [])
      create_site!(name: "elsewhere", host: "elsewhere.localhost", active: true)
      view = open(ctx.conn, @scripts)

      picker =
        "[data-testid=settings-script-elixir] [id^=multi-select-script-sites-elixir][id$=-site_ids]"

      assert has_element?(view, "[data-testid=settings-script-lua]", "On for every site")

      view
      |> element(picker)
      |> render_hook("relation_search", %{"filter" => "site_ids", "value" => ctx.site.name})

      assert has_element?(view, "#{picker} [role=option]", ctx.site.name)
      refute has_element?(view, "#{picker} [role=option]", "elsewhere")

      view
      |> element(picker)
      |> render_hook("relation_toggle", %{
        "filter" => "site_ids",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      settled(view)
      assert has_element?(view, "[data-testid=settings-script-elixir-dirty]", "Changes not saved")

      view |> form("[data-testid=settings-script-elixir] form") |> render_submit()
      settled(view)
      refute has_element?(view, "[data-testid=settings-script-elixir-dirty]")

      assert MishkaCmsCore.Settings.get(@elixir_sites, []) == [ctx.site.id]
      assert has_element?(view, "[data-testid=settings-script-elixir]", "One site may write it")
      assert has_element?(view, picker, ctx.site.name)
    end

    test "a site admin reads whether the site may write it, and that a master chooses", ctx do
      MishkaCmsCore.Settings.put(@elixir_sites, [ctx.site.id])
      view = open(ctx.site_conn, @scripts)

      assert has_element?(view, "[data-testid=settings-script-elixir]", "This site may write it")
      assert has_element?(view, "[data-testid=settings-script-elixir-master-only]")
      refute has_element?(view, "[data-testid=settings-script-elixir] form")
    end

    test "the CMS's own settings page does not draw the list as typed ids" do
      [definition] =
        for d <- MishkaAutomation.Hooks.AutomationSettings.definitions(),
            d.key == @elixir_sites,
            do: d

      refute MishkaCmsCore.Settings.visible?(definition, %{})
    end
  end

  describe "memory runs" do
    @memory @path <> "?section=memory"
    @memory_sites "automation.memory.sites"

    setup do
      on_exit(fn -> MishkaCmsCore.Settings.put(@memory_sites, []) end)
      :ok
    end

    test "a master picks the sites that may run workflows in memory by name, and saves them",
         ctx do
      MishkaCmsCore.Settings.put(@memory_sites, [])
      create_site!(name: "elsewhere", host: "elsewhere.localhost", active: true)
      view = open(ctx.conn, @memory)

      picker =
        "[data-testid=settings-memory-sites] [id^=multi-select-memory-sites][id$=-site_ids]"

      view
      |> element(picker)
      |> render_hook("relation_search", %{"filter" => "site_ids", "value" => ctx.site.name})

      assert has_element?(view, "#{picker} [role=option]", ctx.site.name)
      refute has_element?(view, "#{picker} [role=option]", "elsewhere")

      view
      |> element(picker)
      |> render_hook("relation_toggle", %{
        "filter" => "site_ids",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      settled(view)
      assert has_element?(view, "[data-testid=settings-memory-dirty]", "Changes not saved")

      view |> form("[data-testid=settings-memory-sites] form") |> render_submit()
      settled(view)
      refute has_element?(view, "[data-testid=settings-memory-dirty]")

      assert MishkaCmsCore.Settings.get(@memory_sites, []) == [ctx.site.id]
      assert MishkaAutomation.Memory.on?(ctx.site.id)
      assert has_element?(view, picker, ctx.site.name)
      assert memory_lines(:sites) == [{"0", "1"}]
    end

    test "a master with a site picked in the top bar still picks the sites, and saves them",
         ctx do
      MishkaCmsCore.Settings.put(@memory_sites, [])

      boss =
        MishkaCmsCore.Accounts.User
        |> Ash.Query.filter_input(%{email: "boss@example.com"})
        |> Ash.read_one!(authorize?: false)

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(boss, ctx.site.id)
      view = open(ctx.conn, @memory)

      assert has_element?(view, "[data-testid=settings-memory-sites]", "Off for this site")
      refute has_element?(view, "[data-testid=settings-memory-master-only]")

      picker =
        "[data-testid=settings-memory-sites] [id^=multi-select-memory-sites][id$=-site_ids]"

      view
      |> element(picker)
      |> render_hook("relation_toggle", %{
        "filter" => "site_ids",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      view |> form("[data-testid=settings-memory-sites] form") |> render_submit()
      settled(view)

      assert MishkaCmsCore.Settings.get(@memory_sites, []) == [ctx.site.id]
      assert has_element?(view, "[data-testid=settings-memory-sites]", "On for this site")

      scripts = open(ctx.conn, @path <> "?section=scripts")
      assert has_element?(scripts, "[data-testid=settings-scripts] form")
      refute has_element?(scripts, "[data-testid$=-master-only]")
    end

    test "a master keeps each server's cap with Undo, and a site admin never sees it", ctx do
      key = MishkaAutomation.Memory.NodeCap.key()

      on_exit(fn ->
        MishkaCmsCore.Settings.put(key, nil)
        MishkaAutomation.Memory.NodeCap.refresh()
      end)

      view = open(ctx.conn, @memory)

      assert has_element?(
               view,
               "[data-testid=settings-memory-node-cap]",
               words("Each server's cap")
             )

      view
      |> form("[data-testid=settings-memory-node-cap] form", %{
        "form" => %{"node_at_once" => "2000"}
      })
      |> render_change()

      Leaving.leave(view, "/admin/dashboard/automation")
      assert Leaving.asks?(view)
      render_click(view, "question_cancel", %{})

      view
      |> form("[data-testid=settings-memory-node-cap] form", %{
        "form" => %{"node_at_once" => "2000"}
      })
      |> render_submit()

      settled(view)
      refute Leaving.armed?(view)
      assert MishkaCmsCore.Settings.get(key, nil) == 2000
      assert unmarked(render(view)) =~ "Each server holds at most 2,000 memory runs at once."

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      settled(view)
      assert MishkaCmsCore.Settings.get(key, nil) == nil

      assert memory_lines(:node_cap) == [{nil, "2000"}, {"2000", nil}]

      refute has_element?(open(ctx.site_conn, @memory), "[data-testid=settings-memory-node-cap]")
    end

    test "a site admin reads whether memory runs are on, and that a master chooses", ctx do
      MishkaCmsCore.Settings.put(@memory_sites, [])
      view = open(ctx.site_conn, @memory)

      assert has_element?(view, "[data-testid=settings-memory-sites]", "Off for this site")
      assert has_element?(view, "[data-testid=settings-memory-master-only]")
      refute has_element?(view, "[data-testid=settings-memory-sites] form")

      MishkaCmsCore.Settings.put(@memory_sites, [ctx.site.id])
      view = open(ctx.site_conn, @memory)
      assert has_element?(view, "[data-testid=settings-memory-sites]", "On for this site")
    end

    defp memory_lines(kind) do
      MishkaAutomation.MemoryAction
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(&1.kind == kind))
      |> Enum.sort_by(& &1.at, DateTime)
      |> Enum.map(&{&1.from, &1.to})
    end

    test "a site admin cannot save the list" do
      site_user = %{site_id: Ecto.UUID.generate()}

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.Settings.SitesForm
               |> Ash.Changeset.for_create(:save, %{list: "memory", site_ids: []},
                 actor: site_user,
                 authorize?: false
               )
               |> Ash.create()
    end

    test "the CMS's own settings page does not draw the list as typed ids" do
      [definition] =
        for d <- MishkaAutomation.Hooks.AutomationSettings.definitions(),
            d.key == @memory_sites,
            do: d

      refute MishkaCmsCore.Settings.visible?(definition, %{})
    end
  end

  @workflow "admin:dashboard:automation:workflow"

  defp as(user), do: log_in(build_conn_for_host(), user)

  # What the full admins' "Users" button asks of the CMS's Users page.
  defp full_admins_address(view) do
    [href] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=settings-role-owner-users]")
      |> LazyHTML.attribute("href")

    assert %{path: "/admin/dashboard/account/users", query: query} = URI.parse(href)
    URI.decode_query(query)
  end

  defp person!(ctx, names), do: create_user_with_permissions!(names, site_id: ctx.site.id)

  defp granter!(ctx),
    do: person!(ctx, ["admin:dashboard:automation:*", "admin:dashboard:permission"])

  defp permissions(user) do
    MishkaCmsCore.Accounts.User
    |> Ash.get!(user.id, load: [:permissions], authorize?: false)
    |> Map.fetch!(:permissions)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  # What a person holds of "Open Automation".
  defp held(user),
    do: Enum.filter(permissions(user), &String.starts_with?(&1, Holders.key("open")))

  defp open_holders(view, which),
    do: view |> element("[data-testid=settings-permission-#{which}-change]") |> render_click()

  @holders_picker "[id^=multi-select-][id$=-user_ids]"

  # The people whose chips the field shows.
  defp picked(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#stand-in-1-form [data-role=gervaz-multi-selected] button")
    |> Enum.flat_map(&LazyHTML.attribute(&1, "phx-value-id"))
  end

  # The ids the open list offers for the words of `user`'s address.
  defp offered(view, user) do
    view
    |> element(@holders_picker)
    |> render_hook("relation_search", %{"filter" => "user_ids", "value" => to_string(user.email)})

    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(@holders_picker <> " [role=option]")
    |> Enum.flat_map(&LazyHTML.attribute(&1, "phx-value-id"))
  end

  defp toggle(view, user) do
    offered(view, user)

    view
    |> element(@holders_picker)
    |> render_hook("relation_toggle", %{
      "filter" => "user_ids",
      "id" => user.id,
      "label" => to_string(user.email)
    })
  end

  describe "who may use it" do
    test "the three permission cards are under the roles, each with its way on", ctx do
      view = open(ctx.site_conn, @path <> "?section=who")

      for id <- ~w(open api bots),
          do: assert(has_element?(view, "[data-testid=settings-permission-#{id}]"))

      assert has_element?(
               view,
               "[data-testid=settings-permission-bots]",
               "Bots, as service accounts"
             )

      assert has_element?(
               view,
               ~s([data-testid=settings-permission-bots-open][href="#{MishkaAutomationWeb.Routes.bots_path()}"])
             )

      assert has_element?(
               view,
               "[data-testid=settings-permission-open]",
               to_string(ctx.admin.email)
             )

      assert has_element?(view, "[data-testid=settings-permission-api]", "Nobody yet")

      assert has_element?(
               view,
               "[data-testid=settings-permission-api] [title='admin:api:automation']"
             )

      assert has_element?(view, "[data-testid=settings-permission-api]", "through its API")
      refute has_element?(view, "[data-testid=settings-role-owner]", "automation:* in the CMS")
      assert has_element?(view, "button[data-testid=settings-permission-api-change]")
    end

    test "a role given in a project elsewhere moves the role's count without a reload", ctx do
      viewers = fn view ->
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=settings-role-viewer] > span.text-right")
        |> LazyHTML.text()
        |> String.trim()
      end

      project = create_project!(%{name: "Shop"}, actor: ctx.admin, tenant: ctx.site.id)
      view = open(ctx.site_conn, @path <> "?section=who")
      assert viewers.(view) == "0"

      cara = create_user_with_permissions!([], site_id: ctx.site.id)

      MishkaAutomation.add_member!(
        %{project_id: project.id, user_id: cara.id, role: :viewer},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      settled(view)
      assert viewers.(view) == "1"
    end

    test "a connection made elsewhere is counted beside Connections without a reload", ctx do
      view = open(ctx.site_conn, @path)
      count = "[data-testid=settings-menu-connections-count]"
      refute has_element?(view, count, "1")

      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: "wh-7d1e-secret-for-the-count"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      settled(view)
      assert has_element?(view, count, "1")
    end

    test "the site's live agent keys and its bots are counted, as they are made", ctx do
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      keys = "[data-testid=settings-permission-api]"
      bots = "[data-testid=settings-permission-bots]"
      view = open(ctx.site_conn, @path <> "?section=who")
      assert has_element?(view, keys, "No agent key")
      assert has_element?(view, bots, "No bot yet")

      ended = Hub.hub_key!([name: "old-agent", group: "read"] ++ opts)
      _live = Hub.hub_key!([name: "claude-code", group: "read"] ++ opts)

      ended
      |> Ash.Changeset.for_update(:revoke, %{why: "No longer used"}, opts)
      |> Ash.update!()

      MishkaAutomation.make_bot!(%{name: "Desk bot", job: "Answers from the notes."}, opts)

      settled(view)
      assert has_element?(view, keys, "1 agent key")
      assert has_element?(view, bots, "1 bot, with an account of its own")

      every = open(ctx.conn, @path <> "?section=who")
      assert has_element?(every, keys, "agent key")
      assert has_element?(every, bots, "an account of its own")
    end

    test "a permission card names two people and counts the rest, so the cards keep one height",
         ctx do
      people =
        for _three <- 1..3,
            do:
              create_user_with_permissions!(["admin:dashboard:automation"], site_id: ctx.site.id)

      view = open(ctx.site_conn, @path <> "?section=who")
      card = "[data-testid=settings-permission-open]"

      named =
        Enum.count([ctx.admin | people], &has_element?(view, card, words(to_string(&1.email))))

      assert named == 2
      assert has_element?(view, card, words("2 more"))
    end

    test "Who has it: owners and masters keep it, with why, and only the site's other people are offered",
         ctx do
      cara = person!(ctx, [@workflow])
      dan = person!(ctx, [])
      bea = person!(ctx, ["admin:dashboard:automation:*"])
      elsewhere = create_user_with_permissions!([@workflow], site_id: create_site!().id)
      master = create_user_with_permissions!(["*"])
      granter = granter!(ctx)
      view = granter |> as() |> open(@path <> "?section=who")

      open_holders(view, "open")
      assert has_element?(view, "#settings-role-window", words("Open Automation"))

      owners = "[data-testid=settings-holders-kept-owner]"
      assert has_element?(view, owners, words(People.display(bea)))
      assert has_element?(view, owners, words(People.display(granter)))
      assert has_element?(view, owners, "Owners cannot lose this permission.")
      assert has_element?(view, "[data-testid=settings-holders-kept-master]", "A master")

      html = render(view)
      for other <- [master, elsewhere], do: refute(html =~ to_string(other.email))

      assert picked(view) == [cara.id]
      assert has_element?(view, "[data-role=gervaz-multi-selected]", People.display(cara))
      refute has_element?(view, "[data-role=gervaz-multi-selected]", "@")
      for kept <- [bea, elsewhere, master], do: assert(offered(view, kept) == [])
      assert offered(view, dan) == [dan.id]
    end

    test "Who has it: a site admin who may change permissions gives it, takes it, and undoes",
         ctx do
      cara = person!(ctx, [@workflow, "admin:dashboard:automation:connections"])
      dan = person!(ctx, [])
      view = ctx |> granter!() |> as() |> open(@path <> "?section=who")
      open_holders(view, "open")

      toggle(view, dan)
      toggle(view, cara)
      view |> form("#stand-in-1-form") |> render_submit()

      assert unmarked(render(settled(view))) =~
               "Saved. 3 people have &quot;Open Automation&quot;."

      assert held(dan) == [@workflow]
      assert held(cara) == []
      refute has_element?(view, "[data-testid=settings-holders]")

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      settled(view)
      assert held(dan) == []
      assert held(cara) == Enum.sort([@workflow, "admin:dashboard:automation:connections"])
    end

    test "Who has it: a site admin without the permission area sees who has it, and why not more",
         ctx do
      cara = person!(ctx, [@workflow])
      view = open(ctx.site_conn, @path <> "?section=who")
      assert has_element?(view, "[data-testid=settings-permission-open-change]", "See who has it")

      open_holders(view, "open")

      assert has_element?(
               view,
               "[data-testid=settings-holders-shown]",
               words(People.display(cara))
             )

      assert has_element?(
               view,
               "[data-testid=settings-holders-why]",
               "the permission area of the CMS"
             )

      refute has_element?(view, "#stand-in-1-form")
      refute has_element?(view, "[data-testid=settings-role-window-save]")

      # No link of this part leads to the CMS's Users page, which would refuse them.
      refute render(view) =~ "/admin/dashboard/account/users"
      assert held(cara) == [@workflow]
    end

    test "Who has it: a reader who may not give it sees who has it and who can give it, no form",
         ctx do
      cara = person!(ctx, ["admin:api:automation:workflow"])
      view = ctx |> granter!() |> as() |> open(@path <> "?section=who")

      assert has_element?(
               view,
               "[data-testid=settings-permission-open-change]",
               "Change who has it"
             )

      assert has_element?(view, "[data-testid=settings-permission-api-change]", "See who has it")

      open_holders(view, "api")

      assert has_element?(
               view,
               "[data-testid=settings-holders-why]",
               "A master gives and takes it"
             )

      assert has_element?(
               view,
               "[data-testid=settings-holders-shown]",
               words(People.display(cara))
             )

      refute has_element?(view, "#stand-in-1-form")
      refute has_element?(view, "[data-testid=settings-role-window-save]")

      reader = person!(ctx, ["admin:dashboard:automation:*", "admin:dashboard:permission"])
      assert {:error, _why} = Holders.change("api", [], [cara.id], reader)
      assert permissions(cara) == ["admin:api:automation:workflow"]
    end

    test "Who has it: taking the last permission of a person says so beside Undo", ctx do
      cara = person!(ctx, [@workflow])
      dan = person!(ctx, [@workflow, "admin:api:automation:workflow"])
      view = ctx |> granter!() |> as() |> open(@path <> "?section=who")
      open_holders(view, "open")
      toggle(view, cara)
      toggle(view, dan)
      view |> form("#stand-in-1-form") |> render_submit()

      said = unmarked(render(settled(view)))
      assert said =~ "#{unmarked(People.display(cara))} has no permission of Automation now."
      refute said =~ "#{unmarked(People.display(dan))} has no permission"
      refute said =~ "2 people have no permission"
      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      settled(view)
      assert held(cara) == [@workflow]
    end

    test "Who has it: on All sites each name has its site, the rest opens, searched and by the page",
         ctx do
      other = create_site!()

      named = fn site, n ->
        [@workflow]
        |> create_user_with_permissions!(site_id: site.id)
        |> Ash.Seed.update!(%{name: "Ben #{String.pad_leading(to_string(n), 2, "0")}"})
      end

      for n <- 1..45, do: named.(ctx.site, n)
      named.(other, 46)

      every = open(ctx.conn, @path <> "?section=who")
      open_holders(every, "open")
      shown = "[data-testid=settings-holders-shown]"
      search = "#settings-holders-search-free-form"
      refute has_element?(every, search)
      every |> element("#{shown} [data-testid=settings-holders-more]") |> render_click()

      every |> form(search, form: %{q: "ben 46"}) |> render_change()
      assert has_element?(every, "#{shown} [data-testid=settings-holder]", "Ben 46")
      assert has_element?(every, "#{shown} [data-testid=settings-holder]", other.name)
      refute has_element?(every, "#{shown} [data-testid=settings-holder]", "Ben 01")
      refute has_element?(every, "[data-testid=settings-holders-pager]")

      every |> form(search, form: %{q: ctx.site.name}) |> render_change()

      every
      |> element(
        "[data-testid=settings-holders-pager-button][phx-value-page='3']:not([data-role])"
      )
      |> render_click()

      refute has_element?(every, "#{shown} [data-testid=settings-holder]", "Ben 46")
      every |> form(search, form: %{q: "nobody of this name"}) |> render_change()
      assert has_element?(every, shown, "Nobody of them matches.")

      # A person of one site is told no site: all of them are of it.
      view = open(ctx.site_conn, @path <> "?section=who")
      open_holders(view, "open")
      refute has_element?(view, "[data-testid=settings-holder]", ctx.site.name)
    end

    test "Who has it: a master on a site changes it and reads masters by name; on All sites it is read",
         ctx do
      cara = person!(ctx, [@workflow])
      dan = person!(ctx, [])
      view = ctx |> conn_of(:master) |> open(@path <> "?section=who")
      open_holders(view, "open")
      assert has_element?(view, "[data-testid=settings-holders-kept-master]", "Master265")

      toggle(view, dan)
      view |> form("#stand-in-1-form") |> render_submit()
      settled(view)
      assert held(dan) == [@workflow]

      every = open(ctx.conn, @path <> "?section=who")
      open_holders(every, "open")
      assert has_element?(every, "[data-testid=settings-holders-why]", "Pick a site")

      assert has_element?(
               every,
               "[data-testid=settings-holders-shown]",
               words(People.display(cara))
             )

      refute has_element?(every, "#stand-in-1-form")
    end

    test "Who has it: a card and its window on a phone keep their buttons in reach", ctx do
      view = open(ctx.site_conn, @path <> "?section=who")
      open_holders(view, "open")
      # The window is the shared one, a sheet as wide as a phone, and its chips wrap.
      sheet = "[class*='max-sm:w-full']"
      assert has_element?(view, "#settings-role-window#{sheet}, #settings-role-window #{sheet}")
      assert has_element?(view, "[data-testid=settings-holders-kept-owner] .flex-wrap")
    end

    test "the full admin's row says that it cannot be changed to who may not open the CMS's users",
         ctx do
      view = open(ctx.site_conn, @path <> "?section=who")
      refute has_element?(view, "[data-testid=settings-role-owner-users]")
      view |> element("[data-testid=settings-role-owner-edit]") |> render_click()
      assert unmarked(render(settled(view))) =~ "A full admin may do everything."
      refute has_element?(view, "#stand-in-1-form")
    end

    test "the full admins' row counts them and links to where the permission is changed", ctx do
      _other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      staff = person!(ctx, ["admin:dashboard:automation:*", "admin:dashboard:user"])
      view = staff |> as() |> open(@path <> "?section=who")
      refute has_element?(view, "[data-testid=settings-role-owner-edit]")

      assert has_element?(
               view,
               "[data-testid=settings-role-owner] [title*='admin:dashboard:automation:*']"
             )

      assert has_element?(view, "[data-testid=settings-role-owner]", "3")

      assert full_admins_address(view) == %{
               "users_filter_holds" => MishkaAutomation.People.CmsAccess.all_permission_id(),
               "users_filter_site_id" => ctx.site.id
             }

      view |> element("[data-testid=settings-role-runner-edit]") |> render_click()
      assert has_element?(view, "[data-testid=settings-role-window-elsewhere]", "May raise")

      assert has_element?(
               view,
               "[data-testid=settings-role-window-elsewhere] [title='admin:dashboard:automation:settings']",
               words("Automation settings")
             )
    end

    test "on All sites the full admins are the masters, and Users opens those alone", ctx do
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
      masters = MishkaAutomation.Settings.Roles.holders("admin:dashboard:automation:*", :masters)

      every = open(ctx.conn, @path <> "?section=who")

      assert has_element?(every, "[data-testid=settings-role-owner]", "#{masters.count}")
      assert has_element?(every, "[data-testid=settings-role-owner]", "Masters with every part")
      assert full_admins_address(every)["users_filter_site_id"] == "__nil__"
      assert MishkaAutomationWeb.Settings.Roles.people(nil)["owner"] == masters.count

      assert masters.count <
               MishkaAutomation.Settings.Roles.holders("admin:dashboard:automation:*", nil).count
    end

    test "a role's window saves what the policies read", ctx do
      view = open(ctx.site_conn, @path <> "?section=who")
      view |> element("[data-testid=settings-role-runner-edit]") |> render_click()
      assert has_element?(view, "#stand-in-1-form")

      view
      |> form("#stand-in-1-form", %{
        "form" => %{
          "values" => %{
            "see" => "true",
            "run" => "false",
            "answer" => "false",
            "edit" => "false",
            "publish" => "false"
          }
        }
      })
      |> render_submit()

      assert MishkaAutomation.Settings.Roles.role_abilities("runner", ctx.site.id) == ["see"]
      assert MishkaAutomation.Settings.Roles.holding("run", ctx.site.id) == [:editor, :publisher]
    end
  end

  describe "the limits" do
    test "a value out of range is refused under the field and nothing is saved", ctx do
      view = open(ctx.site_conn, @limits)

      view |> limits_form(%{"form" => %{"limits" => %{"loop_items" => "0"}}}) |> render_change()
      assert has_element?(view, "[data-testid=settings-limits-dirty]")

      view |> limits_form(%{"form" => %{"limits" => %{"loop_items" => "0"}}}) |> render_submit()

      assert has_element?(
               view,
               "[data-testid=settings-limit-loop_items] [role=alert]",
               words("Between 1 and")
             )

      assert Defaults.get(ctx.site.id).groups.max_items == 1000
    end

    test "hub messages show what applies, and less than twice the calls is refused with the least",
         ctx do
      :ok =
        MishkaCmsCore.Runtime.States.SettingsState.put(
          ctx.site.id,
          "automation.hub.messages_per_minute",
          100
        )

      view = open(ctx.site_conn, @limits)
      row = "[data-testid=settings-limit-hub_messages]"
      typed = &%{"form" => %{"limits" => &1}}

      assert has_element?(view, row <> " input[value='240']")

      view |> limits_form(typed.(%{"hub_messages" => "239"})) |> render_change()
      view |> limits_form(typed.(%{"hub_messages" => "239"})) |> render_submit()
      assert has_element?(view, row <> " [role=alert]", words("At least 240 messages"))
      assert SiteLimits.hub_messages(ctx.site.id) == 240

      view |> limits_form(typed.(%{"hub_messages" => "300"})) |> render_change()
      view |> limits_form(typed.(%{"hub_messages" => "300"})) |> render_submit()
      assert render(settled(view)) =~ "The limits are saved."
      assert SiteLimits.hub_messages(ctx.site.id) == 300

      # More calls alone: the messages follow them, and the page shows it.
      view = open(ctx.site_conn, @limits)
      view |> limits_form(typed.(%{"hub_calls" => "200"})) |> render_change()
      view |> limits_form(typed.(%{"hub_calls" => "200"})) |> render_submit()
      settled(view)
      assert ctx.site_conn |> open(@limits) |> has_element?(row <> " input[value='400']")
    end

    test "leaving them asks first while they hold changes: another section, or a link off the page",
         ctx do
      view = open(ctx.site_conn, @limits)
      armed = "#admin-leave-guard[data-armed=true]"
      typed = %{"form" => %{"limits" => %{"loop_items" => "20"}}}

      # A workflow's own number of refused calls wins, higher or lower (`Defaults`).
      assert view |> render() |> unmarked() =~
               ~r/never a looser one. Only its .+Refused calls before its runs are skipped.+ may also be higher./

      view |> form("#site-limits-0-form", typed) |> render_change()
      assert has_element?(view, armed)

      for to <- ["/admin", @path <> "?section=models"] do
        view |> element("#admin-leave-guard") |> render_hook("leaving", %{"to" => to})
        assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
        render_click(view, "question_cancel", %{})
        assert has_element?(view, "[data-testid=settings-limits-dirty]")
      end

      view |> element("[data-testid=settings-limits-discard]") |> render_click()
      settled(view)
      refute has_element?(view, armed)
    end

    test "saved together, read by the engine; Nothing changed; back to the defaults", ctx do
      view = open(ctx.site_conn, @limits)

      view |> element("[data-testid=settings-limits-save]") |> render_click()
      assert render(settled(view)) =~ "Nothing changed."

      typed = %{"form" => %{"limits" => %{"longest_run" => "3", "count_waiting" => "true"}}}
      view |> limits_form(typed) |> render_change()
      view |> limits_form(typed) |> render_submit()

      assert render(settled(view)) =~ "The limits are saved."
      assert %{max_seconds: 10_800, count_waiting: true} = Defaults.get(ctx.site.id).runs
      refute has_element?(view, "[data-testid=settings-limits-dirty]")

      view |> element("[data-testid=settings-limits-defaults]") |> render_click()
      assert render(view) =~ "Put every limit back to its default?"
      asked = unmarked(render(view))
      assert asked =~ "What changes: "
      assert asked =~ "Longest run: 3 hours to 24 hours"
      assert asked =~ ~r/[A-Z][^:;]+: on to off/
      render_submit(view, "question_confirm", %{})

      assert render(settled(view)) =~ "The limits are back to their defaults."
      assert %{max_seconds: 86_400, count_waiting: false} = Defaults.get(ctx.site.id).runs
    end

    test "a switch that is on by default turns off, is saved off and reads back off", ctx do
      view = open(ctx.site_conn, @limits)
      switch = "[data-testid=settings-limit-scripts_on-input]"
      assert has_element?(view, switch <> "[checked]")

      typed = %{"form" => %{"limits" => %{"scripts_on" => "false"}}}
      view |> limits_form(typed) |> render_change()

      refute has_element?(view, switch <> "[checked]")
      assert has_element?(view, "[data-testid=settings-limits-dirty]")

      view |> limits_form(typed) |> render_submit()
      assert render(settled(view)) =~ "The limits are saved."
      refute MishkaAutomation.Script.enabled?(ctx.site.id)

      refute has_element?(open(ctx.site_conn, @limits), switch <> "[checked]")
    end

    test "a number left empty is refused under its row, says nothing was saved and keeps the value",
         ctx do
      view = open(ctx.site_conn, @limits)
      typed = %{"form" => %{"limits" => %{"loop_items" => "", "journal_days" => "40"}}}

      view |> limits_form(typed) |> render_change()
      view |> limits_form(typed) |> render_submit()

      assert has_element?(
               view,
               "[data-testid=settings-limit-loop_items] [role=alert]",
               "A whole number is needed."
             )

      refute render(settled(view)) =~ "The limits are saved."
      assert Defaults.get(ctx.site.id).groups.max_items == 1000
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a row of an extension left empty is refused under its own row", ctx do
      view = open(ctx.site_conn, @limits)
      typed = %{"form" => %{"limits" => %{"hub.key_days" => ""}}}

      view |> limits_form(typed) |> render_change()
      view |> limits_form(typed) |> render_submit()

      assert has_element?(
               view,
               ~s([data-testid="settings-limit-hub.key_days"] [role=alert]),
               "A whole number is needed."
             )

      refute render(settled(view)) =~ "The limits are saved."
    end

    test "the tool list budget left empty is saved as unset, so the host's budget holds again",
         ctx do
      key = MishkaAutomation.Hub.Protocol.Full.budget_key()
      rows = SiteLimits.rows(ctx.site.id)

      assert {:ok, _values} =
               SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"hub.full_budget" => "0"})

      assert MishkaAutomation.Hub.Protocol.Full.budget(ctx.site.id) == nil

      view = open(ctx.site_conn, @limits)
      typed = %{"form" => %{"limits" => %{"hub.full_budget" => ""}}}

      view |> limits_form(typed) |> render_change()
      view |> limits_form(typed) |> render_submit()

      assert render(settled(view)) =~ "The limits are saved."
      refute has_element?(view, "[data-testid=settings-limits-dirty]")
      assert MishkaCmsCore.Settings.get(key, nil, ctx.site.id) == nil

      assert MishkaAutomation.Hub.Protocol.Full.budget(ctx.site.id) ==
               MishkaAutomation.Hub.Protocol.Full.host_budget()

      assert [to_string(MishkaAutomation.Hub.Protocol.Full.host_budget())] ==
               view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query(~s([data-testid="settings-limit-hub.full_budget-input"]))
               |> LazyHTML.attribute("value")
    end

    test "back to the defaults on a site says it reads every site's limits again", ctx do
      view = open(ctx.site_conn, @limits)

      view |> element("[data-testid=settings-limits-defaults]") |> render_click()
      asked = unmarked(render(view))
      assert asked =~ "goes back to every site"
      assert asked =~ "No value changes now"
    end

    test "a master on All sites sets each site's runs at once, for every site without its own",
         ctx do
      forget_settings(["automation.journal.days"])
      view = open(ctx.conn, @limits)

      assert has_element?(
               view,
               "[data-testid=settings-limit-at_once]",
               "Runs at once on each site"
             )

      typed = %{"form" => %{"limits" => %{"journal_days" => "45"}}}
      view |> limits_form(typed) |> render_change()
      view |> limits_form(typed) |> render_submit()

      assert render(settled(view)) =~ "for every site that has not set its own"
      assert SiteLimits.journal_days(ctx.site.id) == 45

      view |> element("[data-testid=settings-limits-defaults]") |> render_click()
      asked = unmarked(render(view))
      assert asked =~ "the value Automation ships with"
      assert asked =~ "45 days to 90 days"
      render_submit(view, "question_confirm", %{})

      assert render(settled(view)) =~ "The limits are back to their defaults."
      assert SiteLimits.journal_days(ctx.site.id) == 90
    end

    test "a save in another window is announced, not written over what is typed", ctx do
      view = open(ctx.site_conn, @limits)

      view
      |> limits_form(%{"form" => %{"limits" => %{"journal_days" => "40"}}})
      |> render_change()

      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"journal_days" => 50})

      settled(view)
      assert has_element?(view, "[data-testid=settings-limits-theirs]")

      view |> element("[data-testid=settings-limits-discard]") |> render_click()
      assert render(settled(view)) =~ "Your changes were discarded."
      refute has_element?(view, "[data-testid=settings-limits-theirs]")
    end

    test "a save keeps the limit somebody else changed, and asks about one both changed", ctx do
      view = open(ctx.site_conn, @limits)
      typed = %{"form" => %{"limits" => %{"journal_days" => "40"}}}
      view |> limits_form(typed) |> render_change()

      rows = SiteLimits.rows(ctx.site.id)
      hers = %{"journal_days" => 50, "agent_rounds" => 7}
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, hers)

      view |> limits_form(typed) |> render_submit()
      said = unmarked(render(settled(view)))
      assert said =~ "Somebody changed this to “50” meanwhile. Save again to keep yours."
      assert said =~ "Somebody else saved this while you had it open."
      assert SiteLimits.journal_days(ctx.site.id) == 50

      agent = "[data-testid=settings-limit-agent_rounds] input[value='7']"
      assert has_element?(view, agent)

      view |> limits_form(%{}) |> render_submit()
      assert render(settled(view)) =~ "The limits are saved."
      kept = SiteLimits.values(rows, ctx.site.id)
      assert {kept["journal_days"], kept["agent_rounds"]} == {40, 7}
    end

    test "a site admin cannot write another site's limits", ctx do
      other = create_site!()
      rows = SiteLimits.rows(other.id)

      assert {:error, _refused} =
               SiteLimits.save(ctx.admin, other.id, rows, %{"journal_days" => 10})

      assert SiteLimits.journal_days(other.id) == 90
    end
  end
end
