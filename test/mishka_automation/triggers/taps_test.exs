# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.TapsTest do
  @moduledoc """
  The CMS event trigger offers every event the core and the installed extensions fire, read from
  their compiled code, and starts on any of them (#144): the picker is per site, a test extension
  (`MishkaAutomation.Test.ProbeShop`) that names no listener starts workflows, its nested records
  reach the run as plain fields with no sensitive one, the same event twice starts one run, a tap
  exists only while an active trigger names its event, nothing is read or queued for a site with
  no trigger, Automation off or a paused workflow, and Publish warns on an event nothing fires
  and refuses a read of a field the event does not hand. A resource's "any way" choice starts
  once for a write through any action of its kind, while a per-action choice hears that action and
  the one a master runs in its place.
  """

  # The taps, the compiled events and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Hooks.ResourceEvents
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.ProbeShop
  alias MishkaAutomation.Triggers.{Events, Taps}
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.ModuleStateCompiler

  @paid "probe_shop:order:paid"
  @refunded "probe_shop:order:refunded"
  @media "cms_core:media:after_create"
  @page MishkaCmsCore.Runtime.Page

  setup_all do
    MishkaInstaller.Event.Discovery.refresh()
  end

  defp listening(event) do
    ctx = live_workflow(%{"type" => "event", "settings" => %{"event" => event}})
    forget_on_exit(ctx.site.id)
    settled()
    ctx
  end

  defp forget_on_exit(site_id) do
    on_exit(fn ->
      Taps.put(site_id, %{})
      settled()
    end)
  end

  defp settled, do: :sys.get_state(Taps)

  # The plugins the event's compiled module runs; an event never compiled runs none.
  defp plugins(event) do
    case ModuleStateCompiler.event_module(event) do
      nil -> []
      module -> Enum.map(module.initialize().plugins, & &1.name)
    end
  end

  defp runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  defp keys(%{id: site_id}), do: site_id |> Events.flat_options() |> Enum.map(&elem(&1, 1))

  defp buyer(site_id) do
    %User{
      id: Ash.UUID.generate(),
      email: "buyer-#{System.unique_integer([:positive])}@site.test",
      name: "Buyer",
      hashed_password: "not for a run",
      totp_secret: "not for a run either",
      site_id: site_id
    }
  end

  describe "the picker" do
    test "offers the core's events on every site and an extension's only where it is installed" do
      plain = create_site!()
      shop = create_site!()
      :ok = Extensions.mark_installed!(shop.id, :mishka_automation, "0.0.1")

      assert @media in keys(plain) and @media in keys(shop)
      refute @paid in keys(plain)
      assert @paid in keys(shop)

      assert length(keys(shop)) > 20, "the picker pages its choices, 20 at a time"

      for key <- keys(shop) do
        refute String.starts_with?(key, "automation:"), "Automation's own plugin points stay out"
        refute String.starts_with?(key, "mishka_installer:")
      end

      groups = shop.id |> Events.options() |> Enum.map(&elem(&1, 0))
      assert "Probe Shop · Order" in groups and "Cms Core · Media" in groups

      assert {"Order: Paid · #{@paid}", @paid} in Events.flat_options(shop.id)
    end

    test "offers an event that asks before something happens only when a workflow can answer it" do
      site = create_site!()
      :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

      assert {:ok, %{kind: :before, answer: nil}} = Events.fetch("probe_shop:order:before_place")
      refute "probe_shop:order:before_place" in keys(site)

      assert {:ok, %{kind: :before, answer: :changeset, label: label}} =
               Events.fetch("cms_core:page:before_create")

      assert unmarked(label) == "Page: before create"
      assert "cms_core:page:before_create" in keys(site)
      assert "title" in Events.field_paths("cms_core:page:before_create")
      refute Events.answering?("cms_core:page:after_create")
    end

    test "tells after every other event of its group one that answers, and that it asks nobody" do
      site = create_site!()

      for {group, choices} <- Events.options(site.id) do
        answers = Enum.map(choices, fn {_words, key} -> Events.answering?(key) end)
        assert answers == Enum.sort(answers), "an answering event stands first in #{group}"

        for {words, key} <- choices do
          assert unmarked(words) =~ "Answers at once, so it cannot ask a person" ==
                   Events.answering?(key),
                 key
        end
      end

      assert {words, _key} =
               site.id |> Events.flat_options() |> List.keyfind("cms_core:page:before_create", 1)

      assert unmarked(words) ==
               "Page: before create. Answers at once, so it cannot ask a person · cms_core:page:before_create"
    end

    test "names the event that tells an answering one once it is done, where there is one" do
      told = &(&1 |> Events.told_after() |> then(fn %{event: event} -> event.key end))
      once = &(&1 |> Events.told_after() |> then(fn %{once: words} -> unmarked(words) end))

      assert told.("cms_core:page:before_create") == "cms_core:page:after_create"
      assert once.("cms_core:page:before_create") == "Start once the page is created instead"

      for %{answer: :changeset, resource: resource, key: key} when resource != nil <- Events.all(),
          %{event: event} <- [Events.told_after(key)] do
        assert event.answer == nil and Events.known?(event.key), key
      end

      refute Events.told_after("cms_core:page:after_create")
      refute Events.told_after("probe_shop:order:before_place")
      refute Events.told_after("nobody:fires:before_this")
      refute Events.told_after(nil)
    end

    test "keeps an event a trigger names that is no longer offered, under its key" do
      assert {"No longer offered", [{"shop:gone:after_x", "shop:gone:after_x"}]} =
               List.last(Events.options(nil, "shop:gone:after_x"))
    end

    test "a resource's events come from the core's notifier, with its fields" do
      entries = ResourceEvents.entries()
      media = MishkaCmsCore.Runtime.Media

      assert %{module: ^media, app: :mishka_cms_core} = Enum.find(entries, &(&1.event == @media))
      assert Enum.any?(entries, &(&1.event == "cms_core:media:after_save"))
      assert {:ok, %{kind: :after, resource: ^media}} = Events.fetch(@media)
      assert "name" in Events.field_paths(@media)
      refute "hashed_password" in Events.field_paths("cms_core:user:after_create")
    end
  end

  describe "any way, or one action" do
    defp master_creates_page(site_id) do
      n = System.unique_integer([:positive])

      @page
      |> Ash.Changeset.for_create(
        :master_create,
        %{
          name: "Any #{n}",
          title: "a",
          path: "/any-#{n}",
          section: "default",
          template: "<div><%= @title %></div>",
          format: :heex,
          site_id: site_id
        },
        authorize?: false
      )
      |> Ash.create!()
    end

    defp master_updates(page, title) do
      page
      |> Ash.Changeset.for_update(:master_update, %{title: title}, authorize?: false)
      |> Ash.update!()
    end

    defp heard_once(ref, site_id) do
      assert_receive {_heard, ^ref, %{queued: 1}, %{site_id: ^site_id, outcome: :queued}}
      refute_received {_heard, ^ref, _queued, %{site_id: ^site_id}}
    end

    test "a resource offers created, changed and removed any way, before its one-action events" do
      site = create_site!()

      [{_group, marked}] =
        Enum.filter(Events.options(site.id), &(unmarked(elem(&1, 0)) == "Cms Core · Media"))

      choices = Enum.map(marked, fn {label, key} -> {unmarked(label), key} end)

      keys = Enum.map(choices, &elem(&1, 1))

      assert Enum.take(keys, 4) == [
               "cms_core:media:any_create",
               "cms_core:media:any_update",
               "cms_core:media:after_save",
               "cms_core:media:any_destroy"
             ]

      assert {"Media: created (any way) · cms_core:media:any_create", "cms_core:media:any_create"} in choices

      assert {"Media: removed (any way) · cms_core:media:any_destroy",
              "cms_core:media:any_destroy"} in choices

      assert {"Media: after form_upload (one action) · cms_core:media:after_form_upload",
              "cms_core:media:after_form_upload"} in choices

      refute "cms_core:media:after_master_form_upload" in keys,
             "one act is one choice, whoever is signed in"

      created = Events.covers("cms_core:media:any_create")
      assert "cms_core:media:after_master_form_upload" in created
      assert "cms_core:media:after_form_upload" in created and @media in created
      refute "cms_core:media:after_save" in created
      refute "cms_core:media:after_update" in created

      assert "name" in Events.field_paths("cms_core:media:any_create")
      assert Events.known?("cms_core:media:any_update")
      refute Events.known?("cms_core:nothing_here:any_create")
      assert Events.covers(@paid) == [@paid]
    end

    test "a create through an action other than :create starts exactly one run" do
      ctx = listening("cms_core:page:any_create")
      ref = watch_telemetry([Taps.heard_event()])
      site_id = ctx.site.id

      master_creates_page(site_id)
      heard_once(ref, site_id)

      create_page!(site_id: site_id)
      heard_once(ref, site_id)

      Oban.drain_queue(queue: :automation)
      assert [%{started_by_kind: :event}, %{started_by_kind: :event}] = runs(ctx)
    end

    test "an act a master has an action of its own for is one choice, read and heard under either name" do
      site = create_site!()
      own = "cms_core:page:after_update"
      masters = "cms_core:page:after_master_update"

      assert Events.covers(own) == [own, masters]
      assert Events.covers(masters) == [own, masters]
      assert {:ok, %{label: label}} = Events.fetch(own)
      assert {:ok, %{label: ^label}} = Events.fetch(masters)

      offered = Enum.map(Events.flat_options(site.id), &elem(&1, 1))
      assert own in offered
      refute masters in offered

      # A trigger that names the master's keeps it, in its own group and under the same words.
      kept = Events.flat_options(site.id, masters)
      assert {words, ^masters} = List.keyfind(kept, masters, 1)
      assert unmarked(words) == "Page: after update (one action) · #{masters}"

      # An action no master has another of, and an event of no resource, hear themselves only.
      assert Events.covers("cms_core:media:after_save") == ["cms_core:media:after_save"]
      assert Events.covers(@paid) == [@paid]
    end

    test "a trigger on either name starts for a site admin's change and for a master's" do
      for event <- ["cms_core:page:after_update", "cms_core:page:after_master_update"] do
        ctx = listening(event)
        ref = watch_telemetry([Taps.heard_event()])
        site_id = ctx.site.id

        page = master_creates_page(site_id)
        page |> master_updates("by a master")
        heard_once(ref, site_id)

        page
        |> Ash.Changeset.for_update(:update, %{title: "by its admin"},
          tenant: site_id,
          authorize?: false
        )
        |> Ash.update!()

        heard_once(ref, site_id)

        Oban.drain_queue(queue: :automation)
        titles = ctx |> runs() |> Enum.map(& &1.input["title"])
        assert Enum.sort(titles) == ["by a master", "by its admin"]
      end
    end

    test "an update through any update action starts one run of each workflow that listens" do
      ctx = listening("cms_core:page:any_update")

      live_workflow(
        %{"type" => "event", "settings" => %{"event" => "cms_core:page:after_update"}},
        site: ctx.site,
        admin: ctx.admin
      )

      settled()
      ref = watch_telemetry([Taps.heard_event()])
      site_id = ctx.site.id

      assert Taps.reaches("cms_core:page:after_update", site_id) ==
               ["cms_core:page:after_update", "cms_core:page:any_update"]

      assert Taps.reaches("cms_core:page:after_master_update", site_id) ==
               ["cms_core:page:after_update", "cms_core:page:any_update"]

      assert Taps.reaches("cms_core:page:after_save", site_id) == []

      page = master_creates_page(site_id)
      master_updates(page, "b")
      assert_receive {_heard, ^ref, %{queued: 2}, %{site_id: ^site_id, outcome: :queued}}

      Oban.drain_queue(queue: :automation)
      assert [one, other] = runs(ctx)
      assert one.workflow_id != other.workflow_id
      assert one.input["title"] == "b" and other.input["title"] == "b"
    end
  end

  describe "an extension's event" do
    test "starts its workflow once per event, with its records as plain fields" do
      ctx = listening(@paid)
      ref = watch_telemetry([Taps.heard_event()])
      site_id = ctx.site.id
      order = buyer(site_id)
      grant = buyer(site_id)

      ProbeShop.paid(order, [grant], site_id)
      assert_receive {_heard, ^ref, %{queued: 1}, %{site_id: ^site_id, outcome: :queued}}

      ProbeShop.paid(order, [grant], site_id)
      assert_receive {_heard, ^ref, %{queued: 1}, %{site_id: ^site_id, outcome: :queued}}

      Oban.drain_queue(queue: :automation)

      assert [run] = runs(ctx), "the same event twice starts one run"
      assert run.started_by_kind == :event
      assert run.input["order"]["email"] == order.email
      assert run.input["site_id"] == site_id
      assert [%{"email" => email}] = run.input["grants"]
      assert email == grant.email

      for secret <- ["hashed_password", "totp_secret"] do
        refute Map.has_key?(run.input["order"], secret)
      end
    end

    test "the event id names the record and its last change" do
      order = %{buyer(nil) | id: "o-1"}
      assert Events.event_id(@paid, %{order: order, grants: []}) == "#{@paid}:o-1:"
      assert Events.event_id(@paid, %{note: "no record"}) == nil
    end
  end

  describe "the taps" do
    test "a tap exists only while an active trigger names its event" do
      ref = watch_telemetry(Taps.tap_events())

      tap = Taps.tap_module(@refunded)
      refute Taps.tapped?(@refunded)
      refute tap in plugins(@refunded)

      ctx = listening(@refunded)

      assert_received {[:mishka_cms, :automation_tap, :tapped], ^ref, _,
                       %{event: @refunded, outcome: :ok}}

      assert Taps.tapped?(@refunded)
      assert tap in plugins(@refunded)

      MishkaAutomation.publish_workflow!(ctx.workflow, opts(ctx))
      settled()
      refute_received {[:mishka_cms, :automation_tap, :tapped], ^ref, _, %{event: @refunded}}

      MishkaAutomation.pause_workflow!(ctx.workflow, opts(ctx))
      settled()

      assert_received {[:mishka_cms, :automation_tap, :untapped], ^ref, _,
                       %{event: @refunded, outcome: :ok}}

      refute Taps.tapped?(@refunded)
      refute tap in plugins(@refunded)
    end

    test "a tap is an ephemeral plugin, so a start without its module drops it with no warning" do
      ref = watch_telemetry(Taps.tap_events())
      _ctx = listening(@refunded)

      assert_received {[:mishka_cms, :automation_tap, :tapped], ^ref, _,
                       %{event: @refunded, outcome: :ok}}

      assert MishkaInstaller.Event.Event.ephemeral?(
               MishkaInstaller.Event.Event.get(:name, Taps.tap_module(@refunded))
             )
    end

    test "an event nothing fires gets no tap" do
      ref = watch_telemetry(Taps.tap_events())
      site = create_site!()
      forget_on_exit(site.id)

      Taps.put(site.id, %{"probe_shop:order:never_fired" => :background})
      settled()

      assert_received {[:mishka_cms, :automation_tap, :tapped], ^ref, _,
                       %{event: "probe_shop:order:never_fired", outcome: :unknown}}

      refute Taps.tapped?("probe_shop:order:never_fired")
    end

    test "nothing is read or queued for a site with no trigger, Automation off or a paused workflow" do
      ctx = listening(@paid)
      ref = watch_telemetry([Taps.heard_event()])
      other = create_site!()
      other_id = other.id
      site_id = ctx.site.id

      assert {_paid, []} = queries(fn -> ProbeShop.paid(buyer(other_id), [], other_id) end)
      assert_received {_heard, ^ref, %{queued: 0}, %{site_id: ^other_id, outcome: :not_listening}}

      Settings.put(Switch.keys().on, false, site_id: site_id)
      assert {_paid, []} = queries(fn -> ProbeShop.paid(buyer(site_id), [], site_id) end)
      assert_received {_heard, ^ref, %{queued: 0}, %{site_id: ^site_id, outcome: :off}}

      Settings.put(Switch.keys().on, true, site_id: site_id)
      MishkaAutomation.pause_workflow!(ctx.workflow, opts(ctx))
      settled()

      refute Taps.listening?(@paid, site_id)
      assert {_paid, []} = queries(fn -> ProbeShop.paid(buyer(site_id), [], site_id) end)
      refute_received {_heard, ^ref, _queued, %{site_id: ^site_id, outcome: :queued}}

      assert %{success: 0} = Oban.drain_queue(queue: :automation)
      assert runs(ctx) == []
    end
  end

  describe "publishing" do
    defp draft(event, path) do
      %{
        "meta" => %{"name" => "Checks an event"},
        "triggers" => [%{"type" => "event", "settings" => %{"event" => event}}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "check",
            "group" => "main",
            "type" => "condition",
            "name" => "Check",
            "settings" => %{"rules" => [%{"path" => path, "op" => "empty"}]}
          }
        ]
      }
    end

    defp ruled(draft, rule) do
      case Draft.definition(draft) do
        {:ok, definition} -> Enum.filter(Draft.warnings(draft, definition), &(&1[:rule] == rule))
        {:error, errors} -> Enum.filter(errors, &(&1[:rule] == rule))
      end
    end

    test "warns on an event nothing fires, never on a core resource's event" do
      assert [%{trigger: 1}] =
               ruled(draft("cms_core:media:after_craete", "input.name"), "trigger_event")

      assert [] = ruled(draft(@media, "input.name"), "trigger_event")
    end

    test "refuses a read of a field the event does not hand" do
      assert [%{step: "check", message: message}] =
               ruled(draft(@media, "input.nonsense"), "input_field")

      assert unmarked(message) =~ "input.nonsense"
      assert [] = ruled(draft(@media, "input.name"), "input_field")
      assert [] = ruled(draft("probe_shop:order:paid", "input.order.anything"), "input_field")
    end

    test "a field read under a wrong path is named with the path the event hands it by" do
      assert [%{message: message}] = ruled(draft(@media, "input.media.name"), "input_field")
      assert unmarked(message) =~ "hands it as input.name."
    end

    test "a run of a draft that reads a field the event does not hand is refused with a sentence",
         ctx do
      ctx = Map.merge(ctx, live_workflow())
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      workflow =
        create_workflow!(
          [name: "Reads a missing field", project_id: ctx.project.id] ++
            [draft: draft(@media, "input.nonsense")],
          opts
        )

      assert {:error, error} =
               MishkaAutomation.start_run(%{workflow_id: workflow.id, sandbox: true}, opts)

      said = MishkaGervaz.Errors.extract_error_message(error, MishkaAutomation.Run)
      assert unmarked(said) =~ ~r/\A[^:]+: .*nonsense.*\. Correct it in the builder first\.\z/
      refute said =~ "Workflow"
    end

    test "an event on a live version that reads a field the event no longer hands fails with one warning",
         ctx do
      ctx = Map.merge(ctx, live_workflow())
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      workflow =
        published_workflow!(
          [name: "Reads a gone field", project_id: ctx.project.id] ++
            [draft: draft(@media, "input.name")],
          opts
        )

      MishkaAutomation.Repo.query!(
        "UPDATE mishka_automation_versions SET definition = " <>
          "jsonb_set(definition, '{steps,0,settings,rules,0,path}', '\"input.nonsense\"') " <>
          "WHERE id = $1",
        [Ecto.UUID.dump!(workflow.live_version_id)]
      )

      [row] = MishkaAutomation.list_triggers!(workflow.id, opts)

      {answer, log} =
        with_log(fn ->
          MishkaAutomation.fire_trigger(row, %{event_id: Ash.UUID.generate(), payload: %{}},
            tenant: row.site_id,
            context: %{private: %{ash_oban?: true}}
          )
        end)

      assert {:ok, %{outcome: :failed, note: note}} = answer
      assert unmarked(note) =~ "Its live version can no longer be read"
      assert [_one] = Regex.scan(~r/\[warning\].*started nothing/, log)
      refute log =~ "[error]"
      assert runs(ctx) == []
    end
  end
end
