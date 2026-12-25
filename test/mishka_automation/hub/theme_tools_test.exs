# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Hub.ThemeToolsTest do
  @moduledoc """
  A theme copied by an agent that holds one key on each of two sites (#215): the export and the
  comparison through a read key, the import held, the publish and the undo each on a card that
  names every change, whatever the site set for the tool, and what a person without the rights, or
  of another site, is told.
  """
  # The settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.ThemeShop

  alias MishkaAutomation.{Events, HubCall, Scope, Theme, ThemeImport, Tools, Wait}
  alias MishkaAutomation.Hub.{Call, Caller, Catalog}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Activity
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.{Layout, Page, Stylesheet}

  defmodule RaisingCard do
    @moduledoc "A `\"hub:card\"` plugin with a bug of its own."
    use MishkaInstaller.Event.Hook, event: "hub:card", initial: %{priority: 1}

    @impl true
    def call(_data), do: raise("a card's own bug")
  end

  @moduletag :capture_log
  @writes ~w(stylesheet js_hook component layout error_page redirect translation page)
          |> Enum.map(&("admin:dashboard:runtime:" <> &1))
  @decides "admin:dashboard:automation:*"

  setup_all do
    if not File.exists?(Tailwind.bin_path()), do: Tailwind.install()
    :ok
  end

  setup do
    master = create_user_with_permissions!(["*"])
    here = site!("here")
    there = site!("there")

    for site <- [here, there],
        do: :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    theme!(here, master)
    picture!(there, "logo")

    %{
      master: master,
      here: here,
      there: there,
      from: create_user_with_permissions!(@writes, site_id: here.id),
      admin: create_user_with_permissions!([@decides | @writes], site_id: there.id)
    }
  end

  defp caller(user, site, facts \\ %{}) do
    {:ok, caller} =
      %{user: user, site_id: site.id, group: "content", read_only: false, client_name: "Claude"}
      |> Map.merge(facts)
      |> Caller.builder()

    caller
  end

  defp call(caller, name, input), do: Call.run(caller, name, %{"input" => input})

  defp bundle!(ctx, person \\ nil, input \\ %{}) do
    key = caller(person || ctx.from, ctx.here, %{read_only: true, group: "read"})
    {:ok, %{"bundle" => bundle}} = call(key, "themes.export", input)
    bundle |> JSON.encode!() |> JSON.decode!()
  end

  defp held!(ctx, person) do
    bundle = ctx |> bundle!() |> pop_in(["parts", "head_code"]) |> elem(1)

    {:ok, %{"import_id" => id}} =
      ctx |> caller_of(person) |> call("themes.import", %{"bundle" => bundle})

    id
  end

  defp caller_of(ctx, person), do: caller(person, ctx.there)

  defp put_theme_limits(nil),
    do: Application.delete_env(:mishka_automation, MishkaAutomation.Theme)

  defp put_theme_limits(limits),
    do: Application.put_env(:mishka_automation, MishkaAutomation.Theme, limits)

  # The card a call opened, answered by `person`, and what the call answers then.
  defp card!(ctx, call_id) do
    row = Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.there.id)
    Ash.get!(Wait, row.card_id, authorize?: false, tenant: ctx.there.id)
  end

  defp approved(ctx, caller, call_id, card) do
    {:ok, _answered} =
      Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

    Call.status(caller, call_id)
  end

  describe "the whole copy" do
    test "a site admin on each side: compared, held, approved on a card that names it, undone",
         ctx do
      # The site would let its agents publish alone; a theme asks all the same.
      {:ok, _} =
        StandIns.set_tool_policy(ctx.admin, ctx.there.id, Tools.of("themes.publish"), :alone)

      key = caller_of(ctx, ctx.admin)
      id = held!(ctx, ctx.admin)
      assert row(Page, ctx.there, "home") == nil

      assert {:asked, %{call: call_id}} = call(key, "themes.publish", %{"import_id" => id})
      card = card!(ctx, call_id)
      body = unmarked(card.decision["body"])

      for line <- [
            "A theme from #{ctx.here.name}: 9 changes.",
            "Stylesheets, new: brand",
            "JavaScript hooks, new: ticker",
            "Components, new: brand-bar",
            "Layouts, new: main",
            "Pages, new: home, home-fr",
            "Code that will run in every visitor's browser: ticker",
            "Never in a theme: the design settings"
          ],
          do: assert(body =~ line, "the card does not say #{line}:\n#{body}")

      assert row(Page, ctx.there, "home") == nil

      assert {:ok, %{"state" => "published"}} = approved(ctx, key, call_id, card)
      assert row(Page, ctx.there, "home").layout_id == row(Layout, ctx.there, "main").id

      assert {:asked, %{call: call_id}} = call(key, "themes.undo", %{"import_id" => id})
      card = card!(ctx, call_id)
      assert unmarked(card.decision["body"]) =~ "Pages, removed again: home, home-fr"
      assert {:ok, %{"state" => "undone"}} = approved(ctx, key, call_id, card)
      assert row(Page, ctx.there, "home") == nil and row(Layout, ctx.there, "main") == nil

      lines = log(ctx.admin)
      assert "Published a theme from #{ctx.here.name}: 9 new, 0 changed." in lines
      assert "Took a theme from #{ctx.here.name} back: 9 removed again, 0 as before." in lines
      assert log(ctx.from) == []
    end

    test "a master on both sites, head code and all", ctx do
      bundle = bundle!(ctx, ctx.master)
      key = caller_of(ctx, ctx.master)

      # The door hands on the bundle as the export made it, none of it struck out on the way.
      {:ok, made} = Theme.export(ctx.here.id, ctx.master)
      made = made |> JSON.encode!() |> JSON.decode!()
      assert Map.delete(bundle, "from") == Map.delete(made, "from")

      assert {:ok, %{"counts" => %{"create" => 10, "blocked" => 0}}} =
               call(key, "themes.compare", %{"bundle" => bundle})

      {:ok, %{"import_id" => id}} = call(key, "themes.import", %{"bundle" => bundle})
      assert {:asked, %{call: call_id}} = call(key, "themes.publish", %{"import_id" => id})
      card = card!(ctx, call_id)
      assert unmarked(card.decision["body"]) =~ "visitor's browser: ticker, Counter"

      {:ok, _} =
        Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.master)

      assert {:ok, %{"state" => "published"}} = Call.status(key, call_id)
    end

    test "a master's one key copies it from site to site, and the bundle never reaches the agent",
         ctx do
      key = caller(ctx.master, ctx.here)
      there = %{"site" => ctx.there.id}
      from = %{"from_site" => ctx.here.host}

      compared = Call.run(key, "themes.compare", Map.put(there, "input", from))
      assert {:ok, %{"counts" => %{"create" => 10, "blocked" => 0}} = said} = compared
      refute Map.has_key?(said, "bundle")

      layouts = Map.put(from, "parts", ["stylesheets", "layouts"])
      narrowed = Call.run(key, "themes.compare", Map.put(there, "input", layouts))
      assert {:ok, %{"items" => items}} = narrowed

      assert items |> Enum.map(& &1["part"]) |> Enum.uniq() |> Enum.sort() ==
               ~w(layouts stylesheets)

      {:ok, %{"import_id" => id}} = Call.run(key, "themes.import", Map.put(there, "input", from))

      publish = Map.put(there, "input", %{"import_id" => id})
      assert {:asked, %{call: call_id}} = Call.run(key, "themes.publish", publish)

      # The card is the changed site's: `card!/2` reads it there.
      card = card!(ctx, call_id)
      assert unmarked(card.decision["body"]) =~ "A theme from #{ctx.here.name}: 10 changes."
      assert Ash.read!(Wait, authorize?: false, tenant: ctx.here.id) == []
      {:ok, _} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.master)
      assert {:ok, %{"state" => "published"}} = Call.status(key, call_id)
      assert row(Page, ctx.there, "home").layout_id == row(Layout, ctx.there, "main").id

      tools = fn site ->
        HubCall
        |> Ash.read!(authorize?: false, tenant: site.id)
        |> Enum.map(& &1.tool)
        |> Enum.uniq()
      end

      assert tools.(ctx.here) == ["themes.export"]
      refute "themes.export" in tools.(ctx.there)
    end

    test "from_site is a master's, held to that site's rules, and one of the two is given", ctx do
      from = %{"from_site" => ctx.here.id}
      theirs = caller_of(ctx, ctx.admin)
      assert {:failed, said} = call(theirs, "themes.compare", from)
      assert unmarked(said) =~ "was not read"

      for input <- [%{}, Map.put(from, "bundle", %{"parts" => %{}})] do
        key = caller_of(ctx, ctx.master)
        assert {:failed, said} = call(key, "themes.compare", input)
        assert unmarked(said) =~ "one of the two"
      end

      for {policy, words} <- [ask: "asks a person before themes.export", never: "says Never"] do
        {:ok, _} =
          StandIns.set_tool_policy(ctx.master, ctx.here.id, Tools.of("themes.export"), policy)

        assert {:failed, said} = ctx |> caller_of(ctx.master) |> call("themes.compare", from)
        assert unmarked(said) =~ words
      end

      assert Ash.read!(Wait, authorize?: false, tenant: ctx.here.id) == []
    end

    test "from_site reads a theme bigger than one call, piece by piece on the server", ctx do
      kept = Application.get_env(:mishka_automation, MishkaAutomation.Theme)
      on_exit(fn -> put_theme_limits(kept) end)
      put_theme_limits(call_bytes: 1_500)

      key = caller_of(ctx, ctx.master)
      from = %{"from_site" => ctx.here.id}

      assert {:ok, %{"counts" => %{"create" => 10, "blocked" => 0}}} =
               call(key, "themes.import", from)

      put_theme_limits(call_bytes: 1_500, items: 4)
      assert {:failed, said} = call(key, "themes.compare", from)
      assert unmarked(said) =~ ~r/\Afrom_site: A theme holds at most 4 items at once/

      put_theme_limits(call_bytes: 1_500)
      bundle = bundle!(ctx, nil, %{"parts" => ["layouts", "pages", "components"]})
      assert {:failed, said} = call(key, "themes.compare", %{"bundle" => bundle})

      assert unmarked(said) =~
               ~r/\Abundle: A call carries at most 1 KiB.*themes.export with after/
    end

    test "a script hands the bundle on as it was exported, its empty lists with it", ctx do
      key = caller(ctx.master, ctx.here)

      answer =
        MishkaAutomation.Test.HubLua.lua_eval(key, """
        local made = assert(hub.call("themes.export", { input = { whole = true } }))
        local there = { site = "#{ctx.there.id}", input = { bundle = made.bundle } }
        return assert(hub.call("themes.compare", there)).counts
        """)

      assert %{"status" => "ok", "result" => %{"create" => 10, "blocked" => 0}} = answer
    end

    test "a theme bigger than an agent reads is refused with its sizes, never cut", ctx do
      text = String.duplicate("<p>Everything ships on Monday.</p>", 1_500)

      create_component!(
        site_id: ctx.here.id,
        name: "long-block",
        template: "<div>#{text}</div>",
        attrs: [],
        slots: [],
        helpers: []
      )

      key = caller(ctx.from, ctx.here)
      assert {:failed, sentence} = call(key, "themes.export", %{})
      assert unmarked(sentence) =~ ~r/\Aparts: This theme is \d+ KiB.*send after "".*whole: true/
      assert unmarked(sentence) =~ ~r/components 2 \(\d+ KiB\)/

      assert {:ok, %{"bundle" => _bundle}} =
               call(key, "themes.export", %{"parts" => ["layouts", "pages"]})

      # Up to that component it comes in pieces.
      assert {:ok, %{"next" => "components/brand-bar" = next}} =
               call(key, "themes.export", %{"after" => ""})

      assert {:failed, alone} = call(key, "themes.export", %{"after" => next})
      assert unmarked(alone) =~ ~r/components\/long-block alone is \d+ KiB/

      {:ok, %{"bundle" => bundle}} = call(key, "themes.export", %{"whole" => true})
      parts = bundle["parts"]["components"]
      assert Enum.any?(parts, &(&1["fields"]["template"] == "<div>#{text}</div>"))
    end

    test "a no writes nothing, and the import still waits", ctx do
      key = caller_of(ctx, ctx.admin)
      id = held!(ctx, ctx.admin)
      {:asked, %{call: call_id}} = call(key, "themes.publish", %{"import_id" => id})

      {:ok, _} =
        ctx
        |> card!(call_id)
        |> Scope.update(
          :answer,
          %{answer: %{"answer" => "rejected", "note" => "Not today"}},
          ctx.admin
        )

      assert {:refused, _why} = Call.status(key, call_id)
      assert row(Layout, ctx.there, "main") == nil
      assert %{state: :held} = Ash.get!(ThemeImport, id, authorize?: false, tenant: ctx.there.id)
    end
  end

  describe "an import that cannot be published any more" do
    setup ctx do
      key = caller_of(ctx, ctx.admin)
      %{key: key, id: held!(ctx, ctx.admin)}
    end

    test "is not offered to a person once a row of it changed on the site", ctx do
      stylesheet!(ctx)
      assert {:refused, why} = call(ctx.key, "themes.publish", %{"import_id" => ctx.id})
      assert inspect(why) =~ "Changed on this site since the theme was imported"
      assert inspect(why) =~ "brand"
      assert Ash.count!(Wait, authorize?: false, tenant: ctx.there.id) == 0
    end

    test "tells the person at their yes when the row changed while the card waited", ctx do
      {:asked, %{call: call_id}} = call(ctx.key, "themes.publish", %{"import_id" => ctx.id})
      stylesheet!(ctx)
      card = card!(ctx, call_id)

      assert {:error, error} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.admin)

      assert Exception.message(error) =~ "Nothing was approved"
      assert Exception.message(error) =~ "Changed on this site since the theme was imported"
      assert %{state: :open} = card!(ctx, call_id)
      assert row(Layout, ctx.there, "main") == nil

      no = %{answer: %{"answer" => "rejected", "note" => "Import it again"}}
      assert {:ok, _ended} = Scope.update(card, :answer, no, ctx.admin)
    end

    test "says that it was undone, not that it is published", ctx do
      for tool <- ["themes.publish", "themes.undo"] do
        {:asked, %{call: call_id}} = call(ctx.key, tool, %{"import_id" => ctx.id})
        assert {:ok, _done} = approved(ctx, ctx.key, call_id, card!(ctx, call_id))
      end

      assert {:refused, why} = call(ctx.key, "themes.publish", %{"import_id" => ctx.id})
      assert inspect(why) =~ "was undone, so it cannot be published again"

      more = %{"bundle" => bundle!(ctx), "import_id" => ctx.id}
      assert {:failed, why} = call(ctx.key, "themes.import", more)
      assert why =~ "was undone"

      assert {:refused, why} = call(ctx.key, "themes.undo", %{"import_id" => ctx.id})
      assert inspect(why) =~ "was undone already"
    end

    # A stylesheet of the import's name, made on the site by a person in the meantime.
    defp stylesheet!(ctx) do
      Ash.create!(
        Stylesheet,
        %{name: "brand", kind: :theme, content: ":root{--brand:teal}"},
        authorize?: false,
        tenant: ctx.there.id
      )
    end
  end

  describe "who" do
    test "the tools are there for one who may write a part, the reads for a read key", ctx do
      names = fn caller, group ->
        for %{name: "themes." <> name} <- Catalog.for(caller, group), do: name
      end

      assert Enum.sort(names.(caller_of(ctx, ctx.admin), "content")) ==
               ~w(compare export import publish undo)

      reader = caller(ctx.admin, ctx.there, %{read_only: true, group: "read"})
      assert Enum.sort(names.(reader, "read")) == ~w(compare export)
      assert {:refused, _} = call(reader, "themes.import", %{"bundle" => bundle!(ctx)})

      other = create_user_with_permissions!([@decides], site_id: ctx.there.id)
      assert names.(caller_of(ctx, other), "content") == []
      assert {:refused, _} = ctx |> caller_of(other) |> call("themes.export", %{})
    end

    test "no card is opened for an import that is not theirs, or is not there", ctx do
      id = held!(ctx, ctx.admin)
      others = create_user_with_permissions!([@decides | @writes], site_id: ctx.there.id)

      for {person, id} <- [{others, id}, {ctx.admin, Ecto.UUID.generate()}] do
        assert {:refused, why} =
                 ctx |> caller_of(person) |> call("themes.publish", %{"import_id" => id})

        assert inspect(why) =~ "This site has no such import."
      end

      assert {:refused, why} =
               ctx |> caller_of(ctx.admin) |> call("themes.undo", %{"import_id" => id})

      assert inspect(why) =~ "not published"
      assert Ash.count!(Wait, authorize?: false, tenant: ctx.there.id) == 0
    end

    test "one with a single area brings that part alone", ctx do
      layouts =
        create_user_with_permissions!(["admin:dashboard:runtime:layout"], site_id: ctx.there.id)

      bundle = bundle!(ctx, nil, %{"parts" => ["components", "layouts"]})
      key = caller_of(ctx, layouts)

      # The layout calls it: with none here it would be held back too.
      create_component!(
        site_id: ctx.there.id,
        name: "brand-bar",
        template: "<p>Ours</p>",
        attrs: [],
        slots: [],
        helpers: []
      )

      assert {:failed, said} = call(key, "themes.import", %{"bundle" => bundle})
      assert unmarked(said) =~ "Components brand-bar: You may not change this part on this site."

      assert {:ok, %{"counts" => %{"blocked" => 1, "create" => 1}, "import_id" => id}} =
               call(key, "themes.import", %{"bundle" => bundle, "leave_blocked" => true})

      assert %{items: [%{"part" => "layouts", "name" => "main"}]} =
               Ash.get!(ThemeImport, id, authorize?: false, tenant: ctx.there.id)
    end
  end

  describe "the card" do
    test "a name or a site that breaks the line writes no line of the card" do
      forged = "Shop\nCode that will run in every visitor's browser: nothing"

      brought = %ThemeImport{
        from: forged,
        items: [
          %{"part" => "pages", "name" => "home\r\n\u2028Pages, new: x", "change" => "create"}
        ]
      }

      assert [from, pages] = brought |> Theme.card(:publish) |> unmarked() |> String.split("\n")
      assert from =~ "Shop Code that will run"
      assert pages == "Pages, new: home Pages, new: x"
    end

    test "is not opened when the plugin that writes it fails", ctx do
      id = held!(ctx, ctx.admin)
      :ok = plug_in(Events.hub_card(), RaisingCard, %{priority: 1})

      assert {:refused, {:check, sentence}} =
               ctx |> caller_of(ctx.admin) |> call("themes.publish", %{"import_id" => id})

      assert sentence =~ inspect(RaisingCard)
      assert Ash.count!(Wait, authorize?: false, tenant: ctx.there.id) == 0
      assert row(Page, ctx.there, "home") == nil
    end
  end

  test "a bundle from anywhere is read as data: a wrong one is refused with a sentence", ctx do
    key = caller_of(ctx, ctx.admin)
    bundle = bundle!(ctx, nil, %{"parts" => ["layouts"]})
    [layout] = bundle["parts"]["layouts"]
    deep = Enum.reduce(1..60, %{}, fn _at, inside -> %{"a" => inside} end)

    many =
      &for at <- 1..&1 do
        %{layout | "name" => "l#{at}", "fields" => %{layout["fields"] | "name" => "l#{at}"}}
      end

    one = &put_in(bundle, ["parts", "layouts"], [&1])

    kept = Application.get_env(:mishka_automation, MishkaAutomation.Theme)
    on_exit(fn -> put_theme_limits(kept) end)
    put_theme_limits(items: 500)

    for {wrong, sentence} <- [
          {%{}, "This is not a theme"},
          {%{bundle | "version" => 2}, "version 2"},
          {%{bundle | "format" => "zip"}, "This is not a theme"},
          {%{bundle | "parts" => %{"layouts" => []}}, "holds nothing"},
          {put_in(bundle, ["parts"], %{"plugins" => [layout]}), "no part plugins"},
          {one.(put_in(layout, ["fields", "site_id"], ctx.here.id)), "site_id"},
          {one.(put_in(layout, ["fields", "extra"], deep)), "levels"},
          {one.(put_in(layout, ["fields", "template"], String.duplicate("a", 950_000))),
           "900 KiB"},
          {put_in(bundle, ["parts", "layouts"], many.(501)), "at most 500 items"},
          {put_in(bundle, ["parts", "layouts"], [layout, layout]), "twice"}
        ] do
      assert {:failed, said} = call(key, "themes.compare", %{"bundle" => wrong})
      assert unmarked(said) =~ sentence
    end

    assert Ash.count!(ThemeImport, authorize?: false) == 0
  end

  defp log(person) do
    %{
      site_id: person.site_id,
      limit: 20,
      resource: to_string(ThemeImport),
      resources: Activity.Helpers.resources_for(person)
    }
    |> Activity.Query.page()
    |> Enum.map(&unmarked(&1.message))
  end
end
