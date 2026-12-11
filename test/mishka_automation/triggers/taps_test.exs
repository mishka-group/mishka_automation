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
  and refuses a read of a field the event does not hand.
  """

  # The taps, the compiled events and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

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

    test "leaves out an event that asks before something happens" do
      site = create_site!()
      :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

      assert {:ok, %{kind: :before}} = Events.fetch("probe_shop:order:before_place")
      assert {:ok, %{kind: :before}} = Events.fetch("cms_core:user:before_create")
      refute "probe_shop:order:before_place" in keys(site)
      refute "cms_core:user:before_create" in keys(site)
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

      assert message =~ "input.nonsense"
      assert [] = ruled(draft(@media, "input.name"), "input_field")
      assert [] = ruled(draft("probe_shop:order:paid", "input.order.anything"), "input_field")
    end
  end
end
