# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ChannelTest do
  @moduledoc """
  A channel a site admin makes without code (#191): one connection of its site that is sent, a
  path under its address and a JSON body with three placeholders. A path that could leave the
  connection's host, a body that is not JSON or holds another placeholder, and a connection of
  another site or of a kind never sent are refused with a sentence; a site reads and writes only
  its own channels, a master any site's; the chat platforms list a site's channels with the
  plugins' (`MishkaAutomation.Hooks.CustomChannels`); and a channel a workflow sends through is
  not removed.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Channel
  alias MishkaAutomation.Settings.Channels

  doctest MishkaAutomation.Channel

  @body ~s({"to": "{{to}}", "text": "{{text}}"})

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    MishkaAutomation.create_connection!(
      %{
        name: "Pager API",
        kind: "bearer",
        secret: "pager-secret-9f3c",
        base_url: "https://pager.example"
      },
      opts
    )

    %{site: site, admin: admin, opts: opts}
  end

  defp attrs(attrs \\ %{}),
    do:
      Map.merge(
        %{name: "Team pager", connection: "Pager API", path: "/v2/messages", body: @body},
        attrs
      )

  defp refusal({:error, %Ash.Error.Invalid{errors: errors}}, field),
    do: Enum.find_value(errors, &(&1.field == field && &1.message))

  describe "saving" do
    test "keeps a connection's name, a path and a body, and is picked by custom.<slug>", ctx do
      channel = MishkaAutomation.create_channel!(attrs(), ctx.opts)

      assert %{slug: "team-pager", method: :post, site_id: site_id} = channel
      assert site_id == ctx.site.id
      assert Channel.key(channel) == "custom.team-pager"

      renamed = MishkaAutomation.update_channel!(channel, %{name: "Night pager"}, ctx.opts)
      assert renamed.slug == "team-pager"
    end

    test "refuses a path that could leave the connection's host", ctx do
      for path <- [
            "//evil.test/x",
            "/../x",
            "/a/../b",
            "http://evil.test",
            "v2",
            "/a b",
            "/{{to}}"
          ] do
        sentence =
          attrs(%{path: path}) |> MishkaAutomation.create_channel(ctx.opts) |> refusal(:path)

        assert sentence =~ "path under the connection's address", "#{path} was taken"
      end
    end

    test "refuses a body that is not JSON or holds another placeholder", ctx do
      assert attrs(%{body: "text={{text}}"})
             |> MishkaAutomation.create_channel(ctx.opts)
             |> refusal(:body) =~ "not JSON"

      assert attrs(%{body: ~s({"k": "{{input.secret}}"})})
             |> MishkaAutomation.create_channel(ctx.opts)
             |> refusal(:body) =~ "may hold only"
    end

    test "keeps the header its service reads a key in, never one that signs or describes", ctx do
      channel =
        MishkaAutomation.create_channel!(attrs(%{key_header: " Idempotency-Key "}), ctx.opts)

      assert channel.key_header == "idempotency-key"

      assert MishkaAutomation.update_channel!(channel, %{key_header: ""}, ctx.opts).key_header ==
               nil

      for header <- ["Authorization", "x-api-key", "Content-Type", "x-mishka-origin", "a b"] do
        sentence =
          attrs(%{name: "Night pager", key_header: header})
          |> MishkaAutomation.create_channel(ctx.opts)
          |> refusal(:key_header)

        assert sentence =~ "Give the name of the header", "#{header} was taken"
      end
    end

    test "refuses a connection of another site and one that is never sent", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      MishkaAutomation.create_connection!(
        %{
          name: "Their API",
          kind: "bearer",
          secret: "their-secret-1",
          base_url: "https://x.example"
        },
        actor: other_admin,
        tenant: other.id
      )

      MishkaAutomation.create_connection!(
        %{name: "Help desk", kind: "webhook_secret", secret: "hook-secret-1"},
        ctx.opts
      )

      for name <- ["Their API", "Help desk"] do
        assert attrs(%{connection: name})
               |> MishkaAutomation.create_channel(ctx.opts)
               |> refusal(:connection) =~ "no connection of this name"
      end
    end
  end

  describe "sites" do
    test "a site reads and writes only its own channels; a master any site's", ctx do
      channel = MishkaAutomation.create_channel!(attrs(), ctx.opts)
      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert MishkaAutomation.list_channels!(actor: stranger, tenant: other.id) == []
      assert {:error, _} = Ash.get(Channel, channel.id, actor: stranger, tenant: ctx.site.id)

      master = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: nil)

      made =
        Channel
        |> Ash.Changeset.for_create(:master_create, attrs(%{name: "Ops", site_id: ctx.site.id}),
          actor: master
        )
        |> Ash.create!()

      assert made.site_id == ctx.site.id

      assert Channel
             |> Ash.Query.for_read(:master_read, %{}, actor: master)
             |> Ash.read!(page: false)
             |> Enum.map(& &1.id)
             |> Enum.sort() == Enum.sort([channel.id, made.id])
    end

    test "a site's channels join the chat platforms, Custom, in one query beside its accounts'",
         ctx do
      MishkaAutomation.create_channel!(attrs(), ctx.opts)

      assert Channels.all() == []

      {channels, queried} = queries(fn -> Channels.all(ctx.site.id) end)

      assert [
               %{
                 key: "custom.team-pager",
                 label: "Team pager",
                 connection: "Pager API",
                 summary: "POST /v2/messages",
                 custom: true,
                 plugin: nil
               }
             ] = channels

      # The part lists both, and each is a table of its own: one read each, however many rows.
      assert Enum.sort(queried) == [
               "mishka_automation_channel_accounts",
               "mishka_automation_channels"
             ]

      assert Channels.all(create_site!().id) == []
    end
  end

  describe "removing" do
    test "is refused while a workflow sends through it, naming it and counting one or many",
         ctx do
      channel = MishkaAutomation.create_channel!(attrs(), ctx.opts)
      project = create_project!(%{name: "Ops"}, ctx.opts)

      draft = %{
        "meta" => %{"name" => "Page the on-call"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "page",
            "group" => "main",
            "type" => "cms.send_message",
            "name" => "Page them",
            "settings" => %{"channel" => "custom.team-pager", "text" => "Deploy done"}
          }
        ]
      }

      workflow = published_workflow!(%{project_id: project.id, draft: draft}, ctx.opts)
      assert workflow.channels == ["custom.team-pager"]

      assert {:error, %Ash.Error.Invalid{errors: [%{message: sentence}]}} =
               MishkaAutomation.destroy_channel(channel, ctx.opts)

      assert unmarked(sentence) =~ "1 workflow sends through this channel"
      assert sentence =~ "Page the on-call"

      second =
        published_workflow!(
          %{project_id: project.id, draft: put_in(draft["meta"]["name"], "Page the lead")},
          ctx.opts
        )

      assert {:error, %Ash.Error.Invalid{errors: [%{message: both}]}} =
               MishkaAutomation.destroy_channel(channel, ctx.opts)

      assert unmarked(both) =~ "2 workflows send through this channel"

      MishkaAutomation.archive_workflow!(workflow, ctx.opts)
      MishkaAutomation.archive_workflow!(second, ctx.opts)
      assert :ok = MishkaAutomation.destroy_channel(channel, ctx.opts)
    end
  end
end
