# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ConnectTest do
  @moduledoc """
  The Connect lines (#188, `MishkaAutomation.Hub.Connect` and Automation's own agents on
  `"hub:connect"`): each agent's setup is what that agent reads (a JSON block parses, Codex's TOML
  parses), a key's lines name the environment variable and carry the real key only when given,
  the browser way carries no key at all, Cursor says when the site does not let it register, and
  an extension adds its own agent while a broken one is dropped.
  """
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.Connect

  @address "https://shop.example/mcp/shop"

  defp lines(key, way, extra \\ %{}) do
    agent = Connect.agent(Connect.agents(), key)
    assert agent.key == key
    Connect.lines(agent, Map.merge(%{address: @address, name: "mishka-shop", way: way}, extra))
  end

  defp texts(blocks), do: blocks |> Enum.reject(& &1[:note]) |> Enum.map(& &1.text)
  # An agent's own lines, without the one that sets the key.
  defp own(blocks), do: blocks |> texts() |> Enum.reject(&(&1 == Connect.key_line()))
  defp all_text(blocks), do: Enum.map_join(blocks, "\n", & &1.text)

  defmodule ExtraAgent do
    use MishkaInstaller.Event.Hook, event: "hub:connect", initial: %{priority: 60}

    @impl true
    def call(%{agents: agents} = data) do
      added = [
        %{key: "zed_test", label: "Zed test", order: 60, lines: &lines/1},
        %{key: "Bad Key!", label: "Broken", lines: &lines/1}
      ]

      {:reply, %{data | agents: agents ++ added}}
    end

    defp lines(%{address: address, name: name}),
      do: [%{title: "Add it", text: "zed mcp add #{name} #{address}"}]
  end

  test "Automation's own agents come in their order, Any client last" do
    keys = Enum.map(Connect.agents(), & &1.key)
    assert Enum.take(keys, 4) == ["claude_code", "codex", "opencode", "cursor"]
    assert List.last(keys) == "any"
  end

  test "an extension adds its agent on hub:connect, and a broken one is dropped" do
    :ok = plug_in("hub:connect", ExtraAgent)

    keys = Enum.map(Connect.agents(), & &1.key)
    assert "zed_test" in keys
    refute Enum.any?(keys, &(&1 =~ "Bad"))
    assert [%{text: "zed mcp add mishka-shop " <> @address}] = lines("zed_test", :browser)
  end

  test "Claude Code: a key names the variable, and its .mcp.json block parses" do
    [_set, add, json] = lines("claude_code", :key)

    assert add.text =~ "claude mcp add --transport http mishka-shop #{@address}"
    assert add.text =~ ~s(Authorization: Bearer $MISHKA_MCP_KEY)

    assert {:ok, %{"mcpServers" => %{"mishka-shop" => server}}} = JSON.decode(json.text)
    assert server["type"] == "http" and server["url"] == @address
    assert server["headers"]["Authorization"] == "Bearer ${MISHKA_MCP_KEY}"
  end

  test "with a key every agent's first block sets it, out of the shell's history, and no line asks for it" do
    :ok = plug_in("hub:connect", ExtraAgent)

    for key <- ~w(claude_code codex opencode cursor any zed_test) do
      [first | own] = lines(key, :key)
      assert first.text == "read -rs MISHKA_MCP_KEY && export MISHKA_MCP_KEY"
      assert first.sub =~ "no history"
      refute all_text(own) =~ "export"
    end
  end

  test "the browser way carries no key or header, and says how to sign in" do
    for key <- ~w(claude_code codex opencode cursor any) do
      text = lines(key, :browser) |> texts() |> Enum.join("\n")
      refute text =~ "Authorization", "#{key} sends a header on the browser way"
      refute text =~ "MISHKA_MCP_KEY"
      assert text =~ @address
    end

    assert lines("claude_code", :browser) |> all_text() =~ "claude mcp login mishka-shop"
    assert lines("codex", :browser) |> all_text() =~ "codex mcp login mishka-shop"
    assert lines("opencode", :browser) |> all_text() =~ "opencode mcp auth mishka-shop"
  end

  test "an MCP open to anyone needs no key and no sign-in, and each agent's file parses" do
    server = fn servers -> Map.fetch!(servers, "mishka-shop")["url"] end

    for key <- ~w(claude_code codex opencode cursor any) do
      text = lines(key, :open) |> all_text()
      assert text =~ @address
      for word <- ~w(Authorization MISHKA_MCP_KEY login), do: refute(text =~ word, key)
    end

    file = fn key -> lines(key, :open) |> texts() |> List.last() end
    assert {:ok, %{"mcpServers" => servers}} = JSON.decode(file.("claude_code"))
    assert server.(servers) == @address
    assert {:ok, %{"mcp_servers" => servers}} = Toml.decode(file.("codex"))
    assert server.(servers) == @address
    assert {:ok, %{"mcp" => %{"servers" => servers}}} = JSON.decode(file.("opencode"))
    assert server.(servers) == @address
    assert {:ok, %{"mcpServers" => servers}} = JSON.decode(file.("cursor"))
    assert server.(servers) == @address
  end

  test "Codex: its config.toml parses and reads the key from the variable" do
    toml = lines("codex", :key) |> texts() |> List.last()

    assert {:ok, %{"mcp_servers" => %{"mishka-shop" => server}}} = Toml.decode(toml)
    assert server == %{"url" => @address, "bearer_token_env_var" => "MISHKA_MCP_KEY"}
  end

  test "Codex: a hyphened MCP's table parses and stays apart from one of the same words with _" do
    tables =
      for path <- ["shop-orders", "shop_orders"] do
        extra = %{
          address: "https://shop.example/mcp/" <> path,
          name: Connect.client_name(nil, path)
        }

        toml = lines("codex", :key, extra) |> texts() |> List.last()
        {:ok, %{"mcp_servers" => servers}} = Toml.decode(toml)
        Map.keys(servers)
      end

    assert [[hyphen], [low]] = tables
    assert String.ends_with?(hyphen, "-shop-orders") and String.ends_with?(low, "-shop_orders")
  end

  describe "the name an agent keeps an MCP under" do
    defp site_named(name) do
      host = "site#{System.unique_integer([:positive])}.test"
      site = create_site!(name: name, host: host, active: true)
      MishkaCmsCore.Test.Admin.cache_site(site)
      site
    end

    test "says its site, so two sites do not clash" do
      assert Connect.client_name(site_named("Green shop").id, "all") == "mishka-green-shop-all"
      assert Connect.client_name(site_named("Café 24!").id, "all") == "mishka-cafe-24-all"
    end

    test "stays short, in whole words" do
      long = site_named("The international garden company of the north")
      assert Connect.client_name(long.id, "all") == "mishka-the-international-all"
    end

    test "has no site when none is known" do
      assert Connect.client_name(Ash.UUID.generate(), "all") == "mishka-all"
    end
  end

  test "OpenCode: its opencode.json parses, oauth off with a key, absent for the browser" do
    [_set, key, %{note: true, text: note}] = lines("opencode", :key)
    assert note =~ "opencode --standalone"
    {:ok, config} = JSON.decode(key.text)
    server = config["mcp"]["servers"]["mishka-shop"]

    assert config["$schema"] == "https://opencode.ai/config.json"
    assert server["type"] == "remote" and server["oauth"] == false
    assert server["headers"]["Authorization"] == "Bearer {env:MISHKA_MCP_KEY}"

    {:ok, browser} = lines("opencode", :browser) |> texts() |> List.first() |> JSON.decode()
    refute Map.has_key?(browser["mcp"]["servers"]["mishka-shop"], "oauth")
  end

  test "OpenCode: both setups are its current config, every server under mcp.servers" do
    remote_fields = ~w(type url headers oauth identity disabled codemode timeout protocol pool)

    for way <- [:key, :browser] do
      {:ok, config} = lines("opencode", way) |> own() |> List.first() |> JSON.decode()

      assert Map.keys(config) |> Enum.sort() == ["$schema", "mcp"]
      assert Map.keys(config["mcp"]) == ["servers"]
      assert %{"mishka-shop" => server} = config["mcp"]["servers"]
      assert %{"type" => "remote", "url" => @address} = server
      assert Map.keys(server) -- remote_fields == []
    end
  end

  test "Cursor: its mcp.json parses; it says to turn on registration when the site has it off" do
    [_set, key, %{note: true, text: note}] = lines("cursor", :key)
    assert note =~ "same terminal"
    {:ok, %{"mcpServers" => %{"mishka-shop" => server}}} = JSON.decode(key.text)
    assert server["headers"]["Authorization"] == "Bearer ${env:MISHKA_MCP_KEY}"

    on = lines("cursor", :browser, %{registration?: true}) |> Enum.find(& &1[:note])
    off = lines("cursor", :browser, %{registration?: false}) |> Enum.find(& &1[:note])
    refute on.text =~ "Agents may register themselves"
    assert off.text =~ "Agents may register themselves"
  end

  test "Any client: a POST of tools/list with the MCP headers" do
    [_set, curl] = lines("any", :key)
    assert curl.text =~ "curl #{@address}"
    assert curl.text =~ "Accept: application/json, text/event-stream"
    assert curl.text =~ ~s("method":"tools/list")
  end

  test "Any client that signs in with the browser gets the address, since a curl opens none" do
    for registration <- [true, false] do
      blocks = lines("any", :browser, %{registration?: registration})
      assert texts(blocks) == [@address]
      refute all_text(blocks) =~ "curl"
      assert Enum.find(blocks, & &1[:note]).text =~ "With a key"
    end

    off = lines("any", :browser, %{registration?: false}) |> Enum.find(& &1[:note])
    assert off.text =~ "Agents may register themselves"
  end

  test "an agent whose lines fail shows none" do
    agent = %Connect{key: "broken", label: "Broken", order: 1, lines: & &1.name}
    setup = %{address: @address, name: "mishka-shop", way: :key}

    log = capture_log(fn -> assert Connect.lines(agent, setup) == [] end)

    assert log =~ "agent broken answered no lines"
  end
end
