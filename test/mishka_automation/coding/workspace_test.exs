# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.WorkspaceTest do
  @moduledoc """
  The rules of the box a site's code runs in (#24, #40): the names it may reach, changed by who holds
  the settings area, on their own site or, by a master, on every site, with each change in the
  activity log; and the box a new run starts in.
  """

  # The plugin's settings are kept in the node's memory, read from a process of their own.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Coding.Workspace
  alias MishkaAutomation.CodingHostChange
  alias MishkaCmsCore.Activity.Query

  doctest Workspace, import: true

  @first ~w(hex.pm repo.hex.pm builds.hex.pm github.com)
  @npm "registry.npmjs.org"

  setup :automation_site

  defp sentence({:error, error}), do: Exception.message(error)

  defp page(site_id, search \\ nil) do
    %{
      site_id: site_id,
      limit: 20,
      resource: to_string(CodingHostChange),
      search: search
    }
    |> Query.page()
  end

  describe "the names a box may reach" do
    test "start with what an Elixir repository needs, and are each site's own", ctx do
      other = create_site!()
      assert Workspace.hosts(ctx.site.id) == @first

      assert {:ok, %{host: @npm}} =
               Workspace.allow(
                 " Registry.NPMJS.org ",
                 "The builder needs it",
                 ctx.site.id,
                 ctx.admin
               )

      assert Workspace.hosts(ctx.site.id) == @first ++ [@npm]
      assert Workspace.hosts(other.id) == @first
    end

    test "a name Automation starts with may be taken off, and put on again", ctx do
      assert {:ok, _change} = Workspace.refuse("github.com", ctx.site.id, ctx.admin)
      refute "github.com" in Workspace.hosts(ctx.site.id)

      assert {:ok, _change} = Workspace.allow("github.com", "It is back", ctx.site.id, ctx.admin)
      assert "github.com" in Workspace.hosts(ctx.site.id)
    end

    test "a master's change on All sites reaches every site, and a site's own word is above it",
         ctx do
      master = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: nil)
      cdn = "cdn-#{System.unique_integer([:positive])}.example.com"
      {:ok, _own} = Workspace.refuse("hex.pm", ctx.site.id, ctx.admin)
      {:ok, _every} = Workspace.allow(cdn, "Every site needs it", nil, master)

      assert cdn in Workspace.hosts(nil)
      assert cdn in Workspace.hosts(ctx.site.id)
      assert cdn in Workspace.hosts(create_site!().id)

      {:ok, _own} = Workspace.refuse(cdn, ctx.site.id, ctx.admin)
      refute cdn in Workspace.hosts(ctx.site.id)
      assert cdn in Workspace.hosts(nil)
      refute "hex.pm" in Workspace.hosts(ctx.site.id)
    end

    test "are only public names: no address, path, port, wildcard or inner name", ctx do
      for bad <- [
            "https://hex.pm",
            "hex.pm/packages",
            "hex.pm:8443",
            "*.hex.pm",
            "10.0.0.7",
            "2130706433",
            "[::1]",
            "localhost",
            "db.internal",
            "printer.local",
            "a@hex.pm",
            "hex..pm",
            "-hex.pm",
            "hex.pm\nevil.test",
            String.duplicate("a", 64) <> ".com",
            ""
          ] do
        assert {:error, _why} = Workspace.host(bad)
        assert {:error, _error} = Workspace.allow(bad, "Because", ctx.site.id, ctx.admin)
      end

      assert Workspace.hosts(ctx.site.id) == @first
    end

    test "need a reason to grow, and a change that changes nothing is said", ctx do
      assert ctx.site.id |> allow(@npm, "", ctx.admin) |> sentence() =~ "Say why"

      assert ctx.site.id |> allow("hex.pm", "Again", ctx.admin) |> sentence() =~
               "already on the list"

      assert "nowhere.test" |> Workspace.refuse(ctx.site.id, ctx.admin) |> sentence() =~
               "not on the list any more"
    end

    test "end at the most a list holds", ctx do
      rows =
        for number <- 1..(Workspace.most() - length(@first)),
            do: %{host: "h#{number}.example.com", allowed: true, site_id: ctx.site.id}

      Ash.Seed.seed!(CodingHostChange, rows)
      assert length(Workspace.hosts(ctx.site.id)) == Workspace.most()
      assert ctx.site.id |> allow(@npm, "One more", ctx.admin) |> sentence() =~ "The list is full"
    end

    test "are changed only by who holds the settings area, on their own site", ctx do
      reader =
        create_user_with_permissions!(["admin:dashboard:automation:agents:write"],
          site_id: ctx.site.id
        )

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )

      for actor <- [reader, stranger], site_id <- [ctx.site.id, nil] do
        assert {:error, _error} = Workspace.allow(@npm, "Because", site_id, actor)
        assert {:error, _error} = Workspace.refuse("hex.pm", site_id, actor)
      end

      assert {:error, _error} = Workspace.allow(@npm, "Because", nil, ctx.admin)
      assert Workspace.hosts(ctx.site.id) == @first
    end

    defp allow(site_id, host, why, actor), do: Workspace.allow(host, why, site_id, actor)
  end

  test "each change is a line of the activity log, with who and why", ctx do
    {:ok, _change} = Workspace.allow(@npm, "The builder needs it", ctx.site.id, ctx.admin)
    {:ok, _change} = Workspace.refuse(@npm, ctx.site.id, ctx.admin)

    assert [refused, allowed] = page(ctx.site.id)
    assert allowed.message =~ @npm and allowed.message =~ "The builder needs it"
    assert allowed.severity == :warn and allowed.user_id == ctx.admin.id
    assert refused.message =~ "is refused from the box"
    assert refused.severity == :info
    assert [_both, _of_it] = page(ctx.site.id, "npmjs")
    assert page(create_site!().id) == []
  end

  test "the box of a new run is a setting of the plugin, and the others stay", ctx do
    assert %{picked: "container", all: [_one | _more]} = Workspace.boxes(ctx.site.id)
    assert {:ok, _saved} = Workspace.pick_box("gvisor", ctx.site.id, ctx.admin)

    assert %{box: "gvisor", rounds: 2, wait: 2} = MishkaAutomation.Coding.settings(ctx.site.id)
    assert {:error, _why} = Workspace.pick_box("none", ctx.site.id, ctx.admin)
    assert %{picked: "gvisor"} = Workspace.boxes(ctx.site.id)
  end
end
