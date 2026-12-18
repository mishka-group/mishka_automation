# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.InternationalNamesTest do
  @moduledoc """
  An international domain name works wherever Automation reads an address someone typed, through
  the core's `MishkaCmsCore.Runtime.Idna`: a step's web address and an outside server's address are
  read in their ACE form (`bücher.example` is `xn--bcher-kva.example`), a server's address is
  stored that way, a master names a site for a hub call by either spelling, a name that is not
  valid is refused with a sentence, and a look-alike stays in its `xn--` form for a person to read.
  """
  # The request stand-in and `allow_private_hosts` are the node's, and the sites are cached in it.
  use MishkaAutomation.Test.Case, async: false

  @moduletag :capture_log

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Hub.{Call, Caller, Servers}
  alias MishkaAutomation.HubServer
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net
  alias MishkaCmsCore.Install.Extensions

  @ace "xn--bcher-kva.example"

  describe "a step's web address" do
    test "an international host is a web address, and a name that is not valid is refused" do
      assert Net.web_url?("https://bücher.example/x")
      assert Net.web_url?("http://#{@ace}/x")
      refute Net.web_url?("ftp://bücher.example/x")
      refute Net.web_url?("https://a_b.bücher.example/x")
    end

    test "is checked on its ACE host, and a refusal says why" do
      assert {:error, inside} = Net.check_address("https://bücher.localhost/x")
      assert inside =~ "inside this network"

      assert {:error, sentence} = Net.check_address("https://a_b.bücher.example/x")
      assert sentence =~ "character a domain name cannot have"

      assert {:error, setting} = Net.url_setting(%{url: " https://a_b.bücher.example/x "})
      assert setting.message == sentence

      assert {:ok, %{url: "https://bücher.example/x"}} =
               Net.url_setting(%{url: "https://bücher.example/x"})
    end

    test "is requested at its ACE host, which the telemetry names" do
      Application.put_env(:mishka_automation, :allow_private_hosts, true)
      on_exit(fn -> Application.delete_env(:mishka_automation, :allow_private_hosts) end)
      test_pid = self()

      Req.Test.stub(Net, fn conn ->
        send(test_pid, {:requested, conn.host})
        Req.Test.json(conn, %{"ok" => true})
      end)

      handler = "international-names-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:mishka_cms, :automation_request, :stop],
        fn _event, _measurements, metadata, pid -> send(pid, {:stopped, metadata.host}) end,
        test_pid
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:ok, %{status: 200}} =
               Net.request(%{method: "GET", url: "https://bücher.localhost/x"})

      assert_receive {:requested, "xn--bcher-kva.localhost"}
      assert_receive {:stopped, "xn--bcher-kva.localhost"}
    end
  end

  describe "a connection's signed address" do
    test "is the ACE host of a Unicode base_url, written either way" do
      connection = %Connection{name: "Books", base_url: "https://bücher.example/api"}

      assert {:ok, "https://#{@ace}/api/stock"} = Sign.address_of(connection, "/stock")
      assert {:ok, "https://#{@ace}/api"} = Sign.address_of(connection, nil)

      assert {:ok, "https://#{@ace}/api/x"} =
               Sign.address_of(connection, "https://#{@ace}/api/x")

      assert {:ok, "https://#{@ace}/api/y"} =
               Sign.address_of(connection, "https://bücher.example/api/y")
    end

    test "an ACE base_url takes a Unicode request, and another host is refused" do
      connection = %Connection{name: "Books", base_url: "https://#{@ace}"}

      assert {:ok, "https://#{@ace}/z"} = Sign.address_of(connection, "https://bücher.example/z")

      assert {:error, :other_host, sentence} =
               Sign.address_of(connection, "https://bucher.example/z")

      assert sentence =~ "bücher.example"
    end
  end

  describe "an outside server's address" do
    setup do
      site = create_site!()
      :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

      admin =
        create_user_with_permissions!(
          ["admin:dashboard:automation:hub", "admin:dashboard:automation:hub:manage"],
          site_id: site.id
        )

      %{site: site, admin: admin}
    end

    defp add(ctx, url) do
      Ash.Changeset.for_create(
        HubServer,
        :add,
        %{name: "Issues", url: url, auth: "none", prefix: "issues"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
    end

    test "written in Unicode is stored in its ACE form", ctx do
      changeset = add(ctx, "https://bücher.example/mcp")

      assert changeset.valid?
      assert Ash.Changeset.get_attribute(changeset, :url) == "https://#{@ace}/mcp"
      assert Servers.address_problem("https://bücher.example/mcp") == nil
    end

    test "that is not a valid name is refused with the sentence of its reason", ctx do
      changeset = add(ctx, "https://a_b.bücher.example/mcp")

      refute changeset.valid?

      assert [%{field: :url, message: sentence}] =
               changeset.errors |> Enum.map(&Map.take(&1, [:field, :message]))

      assert sentence =~ "character a domain name cannot have"

      assert Servers.address_problem("https://a_b.bücher.example/mcp") =~
               "character a domain name"
    end

    test "keeps the rules of an address: https, a host and no inside address", ctx do
      assert Servers.address_problem("http://bücher.example/mcp") =~ "Only https"
      assert Servers.address_problem("bücher.example/mcp") =~ "starts with https://"
      refute add(ctx, "https://127.0.0.1/mcp").valid?
    end
  end

  describe "the site a master names for a hub call" do
    setup do
      site = create_site!()
      other = create_site!(host: "bücher.example")
      :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
      :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
      master = create_user_with_permissions!(["*"])

      {:ok, caller} =
        Caller.builder(%{user: master, site_id: site.id, group: "all", read_only: false})

      page = create_page!(site_id: other.id, language: "de")
      %{caller: caller, other: other, page: page}
    end

    defp pages(caller, site) do
      with {:ok, %{"records" => records}} <-
             Call.run(caller, "runtime:page:read", %{"site" => site}),
           do: {:ok, Enum.map(records, & &1["id"])}
    end

    test "is found by its Unicode or its ACE host, in any case", ctx do
      assert ctx.other.host == @ace

      for site <- ["bücher.example", "Bücher.Example", @ace, String.upcase(@ace), ctx.other.id] do
        assert {:ok, ids} = pages(ctx.caller, site), site
        assert ctx.page.id in ids, site
      end
    end

    test "that is not a valid name is refused with a sentence, and one that is unknown says so",
         ctx do
      for site <- ["xn--zz.example", "ab--cd.example", "a_b.bücher.example"] do
        assert {:refused, {:invalid, sentence, _table}} = pages(ctx.caller, site), site
        assert sentence =~ "id or its host", site
      end

      assert {:refused, {:invalid, sentence, _table}} = pages(ctx.caller, "nowhere.example")
      assert sentence =~ "names no site"
    end
  end
end
