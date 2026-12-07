# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TemplateFeatureTest do
  @moduledoc """
  Featuring a template on one site: everyone of that site sees it featured in the gallery, the
  other sites do not; turning it off and on again is the same row; a person of the site holding
  the templates area and a master may, anyone else is refused; each change is announced on
  telemetry and on the site's template topic.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{Template, Topics}

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: site.id)

    master = create_user_with_permissions!(["admin:dashboard:*"])

    %{site: site, other: other, admin: admin, stranger: stranger, reader: reader, master: master}
  end

  defp featured(site, actor), do: site.id |> Template.featured(actor) |> Map.keys()

  defp entry(site, actor, key) do
    %{actor: actor, site_id: site.id} |> Template.list() |> Enum.find(&(&1.key == key))
  end

  test "featured on one site is featured for its people only, the newest first", ctx do
    ref = watch_telemetry([Template.event(:featured)])

    assert {:ok, row} =
             MishkaAutomation.feature_template("watch_site",
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    {:ok, _row} =
      MishkaAutomation.feature_template("check_addresses", actor: ctx.admin, tenant: ctx.site.id)

    id = row.id
    site_id = ctx.site.id

    assert_received {[:mishka_cms, :automation_templates, :featured], ^ref, %{count: 1},
                     %{id: ^id, site_id: ^site_id, action: :feature}}

    assert row.featured_by_id == ctx.admin.id
    assert featured(ctx.site, ctx.reader) |> Enum.sort() == ~w(check_addresses watch_site)
    assert entry(ctx.site, ctx.reader, "watch_site").featured_at
    assert [] = featured(ctx.other, ctx.stranger)
    refute entry(ctx.other, ctx.stranger, "watch_site").featured_at

    assert {:ok, [newest, _older]} =
             MishkaAutomation.featured_templates(actor: ctx.reader, tenant: ctx.site.id)

    assert newest.key == "check_addresses"
  end

  test "turned off and on again is the one row, and who featured it stays", ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    {:ok, first} = MishkaAutomation.feature_template("watch_site", opts)
    {:ok, off} = MishkaAutomation.unfeature_template("watch_site", opts)

    assert off.id == first.id
    refute off.featured
    assert off.featured_by_id == ctx.admin.id
    assert [] = featured(ctx.site, ctx.admin)

    {:ok, again} = MishkaAutomation.feature_template("watch_site", opts)
    assert again.id == first.id
    assert ["watch_site"] = featured(ctx.site, ctx.admin)
  end

  test "a master acting for the site may; a reader and another site's admin are refused", ctx do
    acting = MishkaCmsCore.Accounts.AdminSite.acting(ctx.master, ctx.site.id)

    assert {:ok, _row} =
             MishkaAutomation.feature_template("watch_site", actor: acting, tenant: ctx.site.id)

    for actor <- [ctx.reader, ctx.stranger] do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.feature_template("check_addresses",
                 actor: actor,
                 tenant: ctx.site.id
               )

      refute MishkaAutomation.can_feature_template?(actor, "check_addresses", tenant: ctx.site.id)
    end

    assert MishkaAutomation.can_feature_template?(ctx.admin, "check_addresses",
             tenant: ctx.site.id
           )

    assert [] = featured(ctx.other, ctx.stranger)
  end

  test "a change is broadcast on the site's template topic only", ctx do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    [site_topic | _every_site] = Topics.templates(ctx.site.id)
    [other_topic | _every_site] = Topics.templates(ctx.other.id)
    endpoint.subscribe(site_topic)
    endpoint.subscribe(other_topic)

    {:ok, row} =
      MishkaAutomation.feature_template("watch_site", actor: ctx.admin, tenant: ctx.site.id)

    id = row.id

    assert_receive %Phoenix.Socket.Broadcast{
      topic: ^site_topic,
      payload: %{resource: MishkaAutomation.TemplateFeature, data: %{id: ^id}}
    }

    refute_received %Phoenix.Socket.Broadcast{topic: ^other_topic}
  end
end
