# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ControlReceiptsTest do
  @moduledoc """
  The saved receipts on the Control room (#82): a source "Receipts" with its count, newest first,
  the level from the status; a trace id opens the stages with "Stopped here"; Status, Who and
  Operation narrow them and go in the address, and Node once receipts of two nodes are seen; on a
  phone the trace opens as a sheet; "Open the record" asks the extensions; a new
  receipt and a late stage arrive by themselves; a reader who may not read a receipt sees neither
  its row nor its count.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index

  @path "/admin/dashboard/automation/control"
  @reader ["admin:dashboard:automation:*", "admin:dashboard:agent:receipts"]

  setup :serve_localhost!

  setup ctx do
    site = Map.get_lazy(ctx, :site, &create_site!/0)
    Fixture.install!(site.id)
    reader = create_user_with_permissions!(@reader, site_id: site.id)
    %{site: site, reader: reader}
  end

  defp open(user, path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    view
  end

  defp all(view, selector, attribute) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.attribute(attribute) |> List.first()))
  end

  defp receipts(view),
    do: all(view, "[data-source=receipt][data-testid=control-line]", "data-receipt")

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  defp at(seconds_ago), do: DateTime.add(DateTime.utc_now(), -seconds_ago, :second)

  # Five operations: two verified, one partly verified (its screen stage waits), one failed and
  # one made by a person.
  defp seed!(site) do
    [
      Fixture.save!(site.id, operation: "blog:post:publish", finished_at: at(50)),
      Fixture.save!(site.id, operation: "blog:post:archive", finished_at: at(40)),
      Fixture.save!(site.id,
        operation: "document:page:publish",
        ui: :pending,
        required: [:action_committed, :db_read_back, :ui_observed],
        finished_at: at(30)
      ),
      Fixture.save!(site.id, operation: "shop:order:refund", failed: true, finished_at: at(20)),
      Fixture.save!(site.id,
        operation: "core:extension:install",
        source: :admin,
        finished_at: at(10)
      )
    ]
  end

  test "the Receipts source shows its count, newest first, the level from the status", ctx do
    rows = seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")

    assert unmarked(text(view, "[data-testid=control-source-receipt] [data-role=count]")) == "5"
    assert receipts(view) == rows |> Enum.reverse() |> Enum.map(& &1.receipt_id)

    levels = Map.new(Enum.zip(receipts(view), all(view, "[data-source=receipt]", "data-level")))
    [verified, _archive, partial, failed, _install] = rows
    assert unmarked(levels[verified.receipt_id]) == "info"
    assert unmarked(levels[partial.receipt_id]) == "warn"
    assert unmarked(levels[failed.receipt_id]) == "error"

    assert has_element?(
             view,
             "[data-receipt=#{failed.receipt_id}]",
             words("shop:order:refund failed at Read back from the database")
           )

    assert has_element?(
             view,
             "[data-receipt=#{partial.receipt_id}]",
             words("document:page:publish partly verified: Seen by a page")
           )
  end

  test "a trace id opens every stage; a failed one shows what was expected and seen", ctx do
    [_one, _two, partial, failed, _five] = seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")

    view
    |> element("[data-receipt=#{failed.receipt_id}] [data-testid=control-line-receipt]")
    |> render_click()

    assert_patch(view, @path <> "?level=debug&receipt=#{failed.receipt_id}&source=receipt")
    render_async(view)

    assert has_element?(view, "[data-testid=control-receipt-pill]", words("Failed"))
    refute has_element?(view, "#control-receipt-trace[phx-mounted]")

    assert all(view, "[data-testid=control-receipt-stage]", "data-status") == [
             "verified",
             "failed"
           ]

    assert all(view, "[data-testid=control-receipt-stage]", "data-stopped") == ["false", "true"]

    assert has_element?(
             view,
             "[data-testid=control-receipt-timeline] [data-role=layer]",
             words("Database")
           )

    assert has_element?(view, "[data-role=expected]", words("published"))
    assert has_element?(view, "[data-role=observed]", words("draft"))
    assert has_element?(view, "[data-testid=control-receipt-chips]", words("1 of 2 verified"))
    assert has_element?(view, "[data-testid=control-receipt-subject]", words(failed.subject_id))

    # A link to a receipt goes to its trace, which stands far down the page.
    view = open(ctx.reader, @path <> "?level=debug&receipt=#{partial.receipt_id}&source=receipt")
    assert has_element?(view, "#control-receipt-trace[tabindex='-1'][phx-mounted*=focus]")

    assert all(view, "[data-testid=control-receipt-stage]", "data-status") == [
             "verified",
             "verified",
             "unverified"
           ]

    assert has_element?(
             view,
             "[data-stopped=true] [data-role=reason]",
             words("still waiting for its evidence")
           )

    assert has_element?(view, "[data-stopped=true] [data-role=name]", words("Seen by a page"))
    assert has_element?(view, "[data-testid=control-receipt-pill]", words("Partly verified"))
  end

  test "Show its stages keeps an open trace open; Only its events looks pressed while on", ctx do
    [_one, _two, _partial, failed, _five] = seed!(ctx.site)
    path = @path <> "?level=debug&receipt=#{failed.receipt_id}&source=receipt"
    view = open(ctx.reader, path)
    assert has_element?(view, "[data-testid=control-receipt-pill]", "Failed")

    view
    |> element("[data-receipt=#{failed.receipt_id}] [data-testid=control-line-stages]")
    |> render_click()

    render_async(view)
    assert has_element?(view, "[data-testid=control-receipt-pill]", "Failed")

    refute view |> element("[data-testid=control-receipt-only]") |> render() =~ "!bg-[#f2f1fc]"
    view |> element("[data-testid=control-receipt-only]") |> render_click()
    assert_patch(view, @path <> "?level=debug&only=1&receipt=#{failed.receipt_id}&source=receipt")
    render_async(view)

    only = view |> element("[data-testid=control-receipt-only]") |> render()
    assert only =~ ~s(aria-pressed="true")
    assert only =~ "!bg-[#f2f1fc]"
  end

  test "status, who and operation combine, agree with the rows and open from the address", ctx do
    [one, two, _partial, failed, install] = seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")

    assert text(view, "[data-testid=control-receipt-rstatus-verified] [data-role=count]") == "3"
    assert text(view, "[data-testid=control-receipt-rsource-person] [data-role=count]") == "1"

    view |> element("[data-testid=control-receipt-rstatus-verified]") |> render_click()
    assert_patch(view, @path <> "?level=debug&rstatus=verified&source=receipt")
    render_async(view)

    assert Enum.sort(receipts(view)) ==
             Enum.sort([one.receipt_id, two.receipt_id, install.receipt_id])

    view |> element("[data-testid=control-receipt-rsource-agent]") |> render_click()
    render_async(view)
    assert Enum.sort(receipts(view)) == Enum.sort([one.receipt_id, two.receipt_id])

    view |> form("form[phx-change=receipt_op]", %{op: "blog:post:archive"}) |> render_change()

    path =
      @path <>
        "?level=debug&op=blog%3Apost%3Aarchive&rsource=agent&rstatus=verified&source=receipt"

    assert_patch(view, path)
    render_async(view)
    assert receipts(view) == [two.receipt_id]

    shared = open(ctx.reader, path)
    assert receipts(shared) == [two.receipt_id]

    view = open(ctx.reader, @path <> "?level=error&source=receipt")
    assert receipts(view) == [failed.receipt_id]
    view = open(ctx.reader, @path <> "?level=debug&q=" <> install.subject_id)
    assert receipts(view) == [install.receipt_id]
  end

  test "Node narrows them, and is offered only when the receipts come from two nodes", ctx do
    here = Fixture.save!(ctx.site.id, operation: "blog:post:publish", node: :web@one)
    path = @path <> "?level=debug&source=receipt"
    view = open(ctx.reader, path)
    refute has_element?(view, "[data-testid=control-receipt-node]")

    there = Fixture.save!(ctx.site.id, operation: "blog:post:archive", node: :web@two)
    view = open(ctx.reader, path)

    assert has_element?(
             view,
             "[data-testid=control-receipt-node] option[value='web@two']",
             words("web@two (1)")
           )

    view
    |> form("form[phx-change=receipt_op]", %{op: "", rnode: :web@two})
    |> render_change()

    render_async(view)
    assert receipts(view) == [there.receipt_id]

    shared = open(ctx.reader, @path <> "?level=debug&rnode=web%40one")
    assert receipts(shared) == [here.receipt_id]
    refute has_element?(shared, "[data-testid=control-receipt-op] option", "blog:post:archive")
  end

  test "the last 30 days are drawn with the Receipts source, by what is picked, and stay live",
       ctx do
    seed!(ctx.site)
    days = "[data-testid=control-receipt-days]"
    refute has_element?(open(ctx.reader, @path), days)

    counts = fn view ->
      Enum.map(
        ~w(verified open failed),
        &text(view, days <> " [data-role=#{&1}] [data-role=count]")
      )
    end

    view = open(ctx.reader, @path <> "?source=receipt")
    assert counts.(view) == ["3", "1", "1"]
    assert length(all(view, days <> " [data-role=day]", "data-day")) == 30

    view = open(ctx.reader, @path <> "?source=receipt&op=shop:order:refund")
    assert counts.(view) == ["0", "0", "1"]

    view |> element("[data-testid=control-source-receipt]") |> render_click()
    render_async(view)
    refute has_element?(view, days)
  end

  test "a receipt whose evidence was removed says so over the stage that is left", ctx do
    Fixture.setting!(ctx.site.id, MishkaAutomation.Settings.SiteLimits.receipt_key(), 90)
    old = Fixture.save!(ctx.site.id, failed: true, finished_at: at(31 * 24 * 60 * 60))
    engine = %{private: %{ash_oban?: true}}
    MishkaAutomation.purge_receipts!(tenant: ctx.site.id, context: engine)

    view = open(ctx.reader, @path <> "?receipt=" <> old.receipt_id)

    assert text(view, "[data-testid=control-receipt-thinned]") =~
             words("The evidence was removed after 31 days.")

    assert text(view, "[data-testid=control-receipt-trace]") =~
             ~r/Started\s*#{DateTime.to_date(old.started_at)} \d\d:\d\d:\d\d/

    assert [_only] = all(view, "[data-testid=control-receipt-stage]", "data-status")
  end

  test "on a phone a row opens its stages as a sheet, which the cross closes", ctx do
    [_one, _two, _partial, failed, _install] = seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")

    view
    |> element("[data-receipt=#{failed.receipt_id}] [data-testid=control-line-sheet]")
    |> render_click()

    render_async(view)

    sheet = view |> element("[data-testid=control-receipt-trace]") |> render()

    for look <- ~w(fixed inset-x-0 bottom-0 max-h-[85vh] overflow-y-auto pb-24),
        do: assert(sheet =~ "max-[640px]:" <> look)

    view |> element("[data-testid=control-receipt-close]") |> render_click()
    refute has_element?(view, "[data-testid=control-receipt-trace]")
  end

  test "a trace opens the record, lets its id be copied, or says it was deleted", ctx do
    page = MishkaCmsCore.Test.Factory.create_page!(site_id: ctx.site.id)

    editor =
      create_user_with_permissions!(["admin:dashboard:runtime:page" | @reader],
        site_id: ctx.site.id
      )

    trace = fn user, resource, id ->
      saved = Fixture.save!(ctx.site.id, resource: resource, subject_id: id)
      open(user, @path <> "?receipt=#{saved.receipt_id}")
    end

    shown = trace.(editor, MishkaCmsCore.Runtime.Page, page.id)
    open = shown |> element("[data-testid=control-receipt-open]") |> render()
    assert open =~ "Open the record"
    assert open =~ page.id
    refute has_element?(shown, "[data-testid=control-receipt-subject]")

    # The reader may read the receipt, and not open pages.
    copied = trace.(ctx.reader, MishkaCmsCore.Runtime.Page, page.id)
    refute has_element?(copied, "[data-testid=control-receipt-open]")
    assert has_element?(copied, "[data-testid=control-receipt-subject]", page.id)

    gone = trace.(editor, MishkaCmsCore.Runtime.Page, Ecto.UUID.generate())
    refute has_element?(gone, "[data-testid=control-receipt-open]")
    assert has_element?(gone, "[data-testid=control-receipt-deleted]", "This record was deleted.")
  end

  test "a new receipt arrives by itself, and an open trace gets its late stage", ctx do
    core =
      Fixture.receipt(ctx.site.id,
        ui: :pending,
        required: [:action_committed, :db_read_back, :ui_observed],
        finished_at: at(5)
      )

    saved = Fixture.save!(ctx.site.id, core)
    view = open(ctx.reader, @path <> "?level=debug&receipt=#{saved.receipt_id}")
    assert receipts(view) == [saved.receipt_id]

    ref = watch_telemetry([Index.log_event(), Index.receipt_trace_event()])
    newer = Fixture.save!(ctx.site.id, operation: "blog:post:archive")

    assert_receive {[:mishka_cms, :automation_control, :log], ^ref, %{lines: 1}, %{newer: true}}
    assert receipts(view) == [newer.receipt_id, saved.receipt_id]

    Fixture.save!(ctx.site.id, Fixture.late_ui(core))
    late = saved.receipt_id

    assert_receive {[:mishka_cms, :automation_control, :receipt_trace], ^ref, _stages,
                    %{receipt_id: ^late}}

    render_async(view)
    assert has_element?(view, "[data-testid=control-receipt-pill]", "Verified")
  end

  defp exporting(view) do
    view |> element("[data-testid=control-export]") |> render_click()
    [form] = all(view, "[id^=control-export-form-] form", "id")
    form
  end

  test "Export the log writes the receipts the page shows, and the lines of runs apart", ctx do
    seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")
    form = exporting(view)

    assert has_element?(view, "input[name='form[holds]'][value=receipts][checked]")
    assert text(view, "label:has(input[value=filters])") =~ "5 receipts now"

    view |> form("#" <> form) |> render_change(%{"form" => %{"holds" => "runs"}})
    assert text(view, "label:has(input[value=filters])") =~ "0 events now"

    view
    |> form("#" <> form)
    |> render_submit(%{"form" => %{"holds" => "receipts", "format" => "csv"}})

    drain()

    assert unmarked(render(view)) =~ "The file is ready: automation-receipts.csv with 5 receipts."
    [src] = all(view, "[data-testid=control-log-download]", "src")

    [_header | rows] =
      build_conn_for_host()
      |> log_in(ctx.reader)
      |> get(src)
      |> response(200)
      |> String.split("\r\n", trim: true)

    assert Enum.map(rows, &(&1 |> String.split(",") |> Enum.at(2))) == receipts(view)
  end

  test "the export of a filtered log keeps Status, Who and Operation", ctx do
    seed!(ctx.site)
    view = open(ctx.reader, @path <> "?level=debug&source=receipt&rstatus=failed")
    form = exporting(view)

    assert text(view, "label:has(input[value=filters])") =~ "1 receipt now"
    view |> form("#" <> form) |> render_submit(%{"form" => %{"format" => "jsonl"}})
    drain()

    assert unmarked(render(view)) =~
             "The file is ready: automation-receipts.jsonl with 1 receipt."
  end

  test "who may not read receipts is not offered a file of them", ctx do
    seed!(ctx.site)

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    view = open(stranger, @path <> "?level=debug")
    exporting(view)

    refute has_element?(view, "input[name='form[holds]']")
    assert text(view, "label:has(input[value=filters])") =~ "0 events now"
  end

  test "a reader who may not read receipts is shown none, and never that there are none", ctx do
    seed!(ctx.site)

    MishkaAutomation.create_alert!(
      %{
        name: "Broken changes",
        source: "receipt",
        more_than: 0,
        within: 5,
        people: [ctx.reader.id]
      },
      actor: ctx.reader,
      tenant: ctx.site.id
    )

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    view = open(stranger, @path <> "?level=debug")

    assert receipts(view) == []
    refute has_element?(view, "[data-testid=control-source-receipt]")
    assert has_element?(view, "[data-testid=control-source-step]")
    assert text(view, "[data-testid=control-alert-chip] [data-role=count]") == "not shown to you"
    view |> element("[data-testid=control-alert-chip]") |> render_click()

    assert text(view, "[data-testid=control-alert-drawer-body]") =~
             "It counts receipts, which you may not read."

    view = open(stranger, @path <> "?level=debug&source=receipt")
    refute has_element?(view, "[data-testid=control-source-receipt] [data-role=count]")

    assert unmarked(text(view, "[data-testid=control-log-empty]")) =~
             "You may not read receipts, so none is shown. The permission \"admin:dashboard:agent:receipts\" lets you read them."

    all = create_user_with_permissions!(["*"], site_id: ctx.site.id)
    view = open(all, @path <> "?level=debug&source=receipt")
    assert text(view, "[data-testid=control-source-receipt] [data-role=count]") == "5"
    refute text(view, "[data-testid=control-alert-chip] [data-role=count]") == "not shown to you"

    hidden = Fixture.save!(ctx.site.id, visibility: ["admin:dashboard:shop:order"])
    view = open(ctx.reader, @path <> "?level=debug&source=receipt")
    refute hidden.receipt_id in receipts(view)
    assert text(view, "[data-testid=control-source-receipt] [data-role=count]") == "5"

    view = open(ctx.reader, @path <> "?receipt=#{hidden.receipt_id}")
    assert has_element?(view, "[data-testid=control-receipt-gone]")
  end

  describe "an alert on receipts" do
    @form "#control-alert-form-1-form"

    defp field?(view, name), do: has_element?(view, "#{@form} [name^='form[#{name}]']")

    test "its form asks for the operation, the status and the stage, and keeps them", ctx do
      seed!(ctx.site)
      view = open(ctx.reader, @path)
      view |> element("[data-testid=control-new-alert]") |> render_click()

      assert field?(view, "level") and field?(view, "contains")
      refute field?(view, "receipt_status") or field?(view, "stage")

      view |> form(@form) |> render_change(%{"form" => %{"source" => "receipt"}})
      refute field?(view, "level") or field?(view, "contains")
      assert field?(view, "receipt_status") and field?(view, "stage")

      view
      |> form(@form)
      |> render_submit(%{
        "form" => %{
          "name" => "Broken changes",
          "source" => "receipt",
          "receipt_status" => "partial",
          "stage" => "db_read_back",
          "more_than" => "0",
          "within" => "5"
        }
      })

      assert [alert] = Ash.read!(MishkaAutomation.Alert, actor: ctx.reader, tenant: ctx.site.id)
      assert {alert.source, alert.level, alert.operation} == {"receipt", "warn", nil}
      assert {alert.receipt_status, alert.stage} == {"partial", "db_read_back"}
    end

    test "its chip counts the receipts it watches, and its drawer shows them", ctx do
      [_one, _two, _partial, failed, _five] = seed!(ctx.site)

      alert =
        MishkaAutomation.create_alert!(
          %{name: "Broken refunds", source: "receipt", operation: "shop:order:refund"}
          |> Map.merge(%{more_than: 0, within: 5, people: [ctx.reader.id]}),
          actor: ctx.reader,
          tenant: ctx.site.id
        )

      view = open(ctx.reader, @path)
      chip = "[data-testid=control-alert-chip][data-id='#{alert.id}']"
      assert unmarked(text(view, chip <> " [data-role=count]")) == "1 now"
      assert has_element?(view, chip <> "[data-hot=true]")

      view |> element(chip) |> render_click()

      assert has_element?(
               view,
               "[data-testid=control-alert-drawer-body]",
               words("shop:order:refund")
             )

      view |> element("[data-testid=control-alert-show]") |> render_click()
      assert_patch(view)
      render_async(view)
      assert receipts(view) == [failed.receipt_id]
    end
  end
end
