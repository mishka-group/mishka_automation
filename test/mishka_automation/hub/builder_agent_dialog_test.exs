# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BuilderAgentDialogTest do
  @moduledoc """
  What Automation answers the builder's "Connect an agent" dialog (ADR 0031, amendment "The
  builder connects an agent in a dialog"), through the builder's own events: the guide (the MCP of
  the editor, its agents, whether the person may make a key, the tips and the topics to follow), a
  key made for a site admin and for a master and refused to anyone the key policy refuses, the
  open document's decision cards the person may answer, a person's approve and reject, never an
  agent's, and the status that turns the dialog's test "Connected".
  """
  # The settings memory and the builder's events are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hooks.BuilderAgentStatus
  alias MishkaAutomation.Hub.Settings
  alias MishkaAutomation.{HubCall, HubClient, Wait}
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Test.Admin

  @keys "admin:dashboard:automation:hub:keys"
  @decide "admin:dashboard:automation:decision"

  setup do
    site = create_site!(host: "dialog#{System.unique_integer([:positive])}.test", active: true)
    Admin.cache_site(site)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    on_exit(fn ->
      SettingsState.delete(site.id, Settings.group_off_key("content"))
      SettingsState.delete(site.id, Settings.group_off_key("dev"))
    end)

    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

    person =
      create_user_with_permissions!([@keys, @decide, "admin:dashboard:builder"], site_id: site.id)

    master = create_user_with_permissions!(["admin:dashboard:*"])
    member = create_user_with_permissions!([], site_id: site.id)

    %{site: site, admin: admin, person: person, master: master, member: member}
  end

  defp base(site, actor, section, id \\ Ecto.UUID.generate()),
    do: %{section: section, resource_id: id, site_id: site.id, actor: actor}

  defp guide(site, actor, section \\ "page") do
    site
    |> base(actor, section)
    |> Map.merge(%{on?: true, entries: [], guide: nil})
    |> then(&Events.transform("builder:agent:connect", &1))
    |> Map.get(:guide)
  end

  defp key(site, actor, section \\ "page") do
    site
    |> base(actor, section)
    |> Map.merge(%{agent: "claude_code", result: nil})
    |> then(&Events.transform("builder:agent:key", &1))
    |> Map.get(:result)
  end

  defp card!(site, document_id, asked, extra \\ %{}) do
    until = DateTime.add(DateTime.utc_now(), 3600, :second)

    decision =
      Map.merge(
        %{
          "kind" => "approval",
          "title" => "An agent asks to use builder:document:apply",
          "tool" => "builder:document:apply",
          "agent" => "Claude Code",
          "body" => "id: #{document_id}",
          "about" => %{"id" => document_id},
          "acts_as" => Enum.find_value(asked, fn "user:" <> id -> id end),
          "answered_by" => asked
        },
        extra
      )

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{decision: decision, title: decision["title"], asked: asked, until: until},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp cards(site, actor, id, message \\ nil) do
    site
    |> base(actor, "page", id)
    |> Map.merge(%{message: message, cards: [], reasons: []})
    |> then(&Events.transform("builder:agent:cards", &1))
  end

  defp answer(site, actor, id, card_id, answer, extra \\ %{}) do
    site
    |> base(actor, "page", id)
    |> Map.merge(%{card_id: card_id, answer: answer, reason_kind: nil, note: nil, context: %{}})
    |> Map.merge(extra)
    |> Map.put(:result, nil)
    |> then(&Events.transform("builder:agent:answer", &1))
    |> Map.get(:result)
  end

  defp stored(site, card), do: Ash.get!(Wait, card.id, authorize?: false, tenant: site.id)

  describe "the guide" do
    test "names the content MCP on a page, every agent with its browser lines, and the topics",
         %{site: site, person: person} do
      assert %{mcp: mcp, agents: agents, key: :ok, tips: tips, watch: watch} = guide(site, person)

      assert mcp.key == "content" and String.ends_with?(mcp.address, "/mcp/content")
      assert mcp.address =~ site.host
      assert is_binary(mcp.about) and mcp.about != ""

      assert Enum.map(agents, & &1.key) ==
               Enum.map(MishkaAutomation.Hub.Connect.agents(), & &1.key)

      assert Enum.all?(agents, fn agent -> Enum.any?(agent.browser, &(&1.text =~ mcp.address)) end)

      assert "acts_as_you" in Enum.map(tips, & &1.key)
      refute "read_only" in Enum.map(tips, & &1.key)
      assert Enum.all?(tips, &(&1.tone in [:info, :warn, :bad]))

      assert watch.cards == ["automation:wait:#{site.id}:changed"]

      assert Enum.sort(watch.connect) ==
               Enum.sort([
                 "automation:hub_clients:#{site.id}:created",
                 "automation:hub_call:#{site.id}:created"
               ])
    end

    test "the workflow builder names the dev MCP", %{site: site, person: person} do
      assert %{mcp: %{key: "dev", address: address}} =
               guide(site, person, MishkaAutomationWeb.Builder.WorkflowKind.key())

      assert String.ends_with?(address, "/mcp/dev")
    end

    test "a person the key policy refuses is told so, and a site user's sign-in stays read only",
         %{site: site, member: member} do
      assert %{key: {:refused, sentence}, tips: tips} = guide(site, member)
      assert sentence =~ "browser"
      assert %{tone: :bad} = Enum.find(tips, &(&1.key == "read_only"))
    end

    test "a site whose MCP is off has no guide", %{site: site, admin: admin, person: person} do
      {:ok, _off} =
        MishkaAutomation.switch_hub_group("content", true, actor: admin, tenant: site.id)

      assert guide(site, person) == nil
    end
  end

  describe "a key made in the dialog" do
    for who <- [:person, :master] do
      test "#{who}: a key for that person on the content MCP, able to change things, shown once",
           ctx do
        actor = Map.fetch!(ctx, unquote(who))

        assert {:ok, %{id: id, token: token, blocks: blocks, read_only: false, name: name}} =
                 key(ctx.site, actor)

        assert name =~ ~r/\Aclaude-code-builder-[0-9a-f]{4}\z/
        assert [%{text: "read -rs MISHKA_MCP_KEY" <> _set} | _lines] = blocks
        refute inspect(blocks) =~ token

        client = Ash.get!(HubClient, id, authorize?: false, tenant: ctx.site.id)
        assert %HubClient{kind: :key, group: "content", read_only: false} = client
        assert client.user_id == actor.id and client.site_id == ctx.site.id
        refute inspect(client) =~ token
      end
    end

    test "two keys made in a row are two keys with two names", %{site: site, person: person} do
      assert {:ok, one} = key(site, person)
      assert {:ok, two} = key(site, person)
      assert one.id != two.id and one.name != two.name
    end

    test "anyone the key policy refuses gets the sentence and no key", %{
      site: site,
      member: member
    } do
      assert {:error, sentence} = key(site, member)
      assert is_binary(sentence) and sentence != ""
      assert Ash.read!(HubClient, authorize?: false, tenant: site.id) == []
    end

    test "with the MCP off no key is made", %{site: site, admin: admin, person: person} do
      {:ok, _off} =
        MishkaAutomation.switch_hub_group("content", true, actor: admin, tenant: site.id)

      assert {:error, _sentence} = key(site, person)
      assert Ash.read!(HubClient, authorize?: false, tenant: site.id) == []
    end
  end

  describe "the document's cards" do
    test "only this document's, only those the person may answer, and the refusal's reasons", %{
      site: site,
      person: person,
      member: member,
      master: master
    } do
      document = Ecto.UUID.generate()
      mine = card!(site, document, ["user:" <> person.id])
      theirs = card!(site, document, ["user:" <> member.id])
      _elsewhere = card!(site, Ecto.UUID.generate(), ["user:" <> person.id])

      assert %{cards: [shown], reasons: [_ | _] = reasons} = cards(site, person, document)
      assert shown.id == mine.id and shown.agent == "Claude Code" and shown.locked == nil
      assert shown.tool == "builder:document:apply"
      assert Enum.all?(reasons, &(is_binary(&1.key) and is_binary(&1.label)))

      assert %{cards: both} = cards(site, master, document)
      assert Enum.sort(Enum.map(both, & &1.id)) == Enum.sort([mine.id, theirs.id])
    end

    test "a broadcast about any other card reads nothing, one about a hub card reads again", %{
      site: site,
      person: person
    } do
      document = Ecto.UUID.generate()
      card = card!(site, document, ["user:" <> person.id])

      assert %{cards: :unchanged} =
               cards(site, person, document, %{data: %Wait{purpose: :alert}})

      assert %{cards: [%{id: id}]} = cards(site, person, document, %{data: card})
      assert id == card.id
    end
  end

  describe "answering a card" do
    setup %{site: site, person: person} do
      document = Ecto.UUID.generate()
      %{document: document, card: card!(site, document, ["user:" <> person.id])}
    end

    test "Approve answers it as the person", ctx do
      ref =
        :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_card, :answered]])

      assert {:ok, sentence} = answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :approve)
      assert sentence =~ "Approved"

      assert %Wait{state: :answered, answer: %{"answer" => "approved"}} =
               stored(ctx.site, ctx.card)

      assert stored(ctx.site, ctx.card).answered_by_id == ctx.person.id

      card_id = ctx.card.id

      assert_receive {[:mishka_cms, :automation_card, :answered], ^ref, %{count: 1},
                      %{wait_id: ^card_id, where: :builder}}

      assert {:error, gone} = answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :approve)
      assert gone =~ "answered or gone"
    end

    test "Reject keeps the reason and the person's words, and asks for words", ctx do
      assert {:error, _needs_words} =
               answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :reject, %{
                 reason_kind: "not_now",
                 note: "   "
               })

      assert %Wait{state: :open} = stored(ctx.site, ctx.card)

      assert {:ok, _sentence} =
               answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :reject, %{
                 reason_kind: "not_now",
                 note: "  Not before Friday.  "
               })

      assert %Wait{state: :answered, answer: answer} = stored(ctx.site, ctx.card)

      assert %{"answer" => "rejected", "reason_kind" => "not_now", "note" => "Not before Friday."} =
               answer
    end

    test "an unknown reason is kept as other", ctx do
      assert {:ok, _sentence} =
               answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :reject, %{
                 reason_kind: "drop table",
                 note: "No."
               })

      assert %{"reason_kind" => "other"} = stored(ctx.site, ctx.card).answer
    end

    test "an agent never answers, whoever it acts as", ctx do
      agent = %{shared: %{hub: %{client_name: "Claude Code", group: "content"}}}

      assert {:error, sentence} =
               answer(ctx.site, ctx.person, ctx.document, ctx.card.id, :approve, %{context: agent})

      assert sentence =~ "Only a person"
      assert %Wait{state: :open} = stored(ctx.site, ctx.card)
    end

    test "a person the card does not ask, or a card of another document, is refused", ctx do
      assert {:error, _gone} = answer(ctx.site, ctx.member, ctx.document, ctx.card.id, :approve)

      assert {:error, _gone} =
               answer(ctx.site, ctx.person, Ecto.UUID.generate(), ctx.card.id, :approve)

      assert %Wait{state: :open} = stored(ctx.site, ctx.card)
    end
  end

  describe "a card whose call acts as a master" do
    setup %{site: site, master: master} do
      document = Ecto.UUID.generate()
      %{document: document, card: card!(site, document, ["user:" <> master.id])}
    end

    test "the site's admin reads it with who may answer, and cannot answer it", ctx do
      assert %{cards: [shown]} = cards(ctx.site, ctx.admin, ctx.document)

      assert shown.id == ctx.card.id and
               shown.locked ==
                 "Only a master can answer this one: the agent asks as somebody who is not of this site."

      for answer <- [:approve, :reject] do
        assert {:error, sentence} =
                 answer(ctx.site, ctx.admin, ctx.document, ctx.card.id, answer, %{note: "No."})

        assert sentence ==
                 "Only a master can answer this one: the agent asks as somebody who is not of this site."
      end

      assert %Wait{state: :open} = stored(ctx.site, ctx.card)
    end

    test "the master it acts as answers it, and no agent does", ctx do
      agent = %{shared: %{hub: %{client_name: "Claude Code", group: "content"}}}

      assert %{cards: [%{locked: nil}]} = cards(ctx.site, ctx.master, ctx.document)

      assert {:error, _only_a_person} =
               answer(ctx.site, ctx.master, ctx.document, ctx.card.id, :approve, %{context: agent})

      assert %Wait{state: :open} = stored(ctx.site, ctx.card)
      assert {:ok, _sentence} = answer(ctx.site, ctx.master, ctx.document, ctx.card.id, :approve)
      assert %Wait{state: :answered, answered_by_id: by} = stored(ctx.site, ctx.card)
      assert by == ctx.master.id
    end
  end

  describe "the connect status" do
    setup do
      %{since: DateTime.add(DateTime.utc_now(), -5, :second), user: Ecto.UUID.generate()}
    end

    test "the person's browser sign-in since the test began is signed in", ctx do
      client = %HubClient{
        kind: :agent,
        user_id: ctx.user,
        name: "Codex",
        inserted_at: DateTime.utc_now()
      }

      assert %{state: :signed_in, name: "Codex"} =
               BuilderAgentStatus.status(%{data: client}, ctx.user, ctx.since, nil)

      old = %{client | inserted_at: DateTime.add(ctx.since, -60, :second)}
      assert BuilderAgentStatus.status(%{data: old}, ctx.user, ctx.since, nil) == nil

      assert BuilderAgentStatus.status(%{data: client}, Ecto.UUID.generate(), ctx.since, nil) ==
               nil
    end

    test "a call through the key made in the dialog, or any of the person's, is called", ctx do
      key_id = Ecto.UUID.generate()
      call = %HubCall{user_id: ctx.user, client_id: key_id, inserted_at: DateTime.utc_now()}

      assert %{state: :called} =
               BuilderAgentStatus.status(%{data: call}, ctx.user, ctx.since, key_id)

      assert %{state: :called} =
               BuilderAgentStatus.status(%{data: call}, ctx.user, ctx.since, nil)

      assert BuilderAgentStatus.status(%{data: call}, ctx.user, ctx.since, Ecto.UUID.generate()) ==
               nil
    end

    test "it answers the builder's event for the person on the page", ctx do
      person = %{id: ctx.user}

      call = %HubCall{
        user_id: ctx.user,
        client_id: Ecto.UUID.generate(),
        inserted_at: DateTime.utc_now()
      }

      payload = %{
        section: "page",
        resource_id: Ecto.UUID.generate(),
        site_id: Ecto.UUID.generate(),
        actor: person,
        since: ctx.since,
        key_id: nil,
        message: %{data: call},
        status: nil
      }

      assert %{status: %{state: :called}} = Events.transform("builder:agent:status", payload)
    end
  end
end
