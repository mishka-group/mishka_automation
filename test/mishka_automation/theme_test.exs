# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ThemeTest do
  @moduledoc """
  A theme copied from one site to another (#215): what the bundle says and never says, what the
  comparison names, that a publish is all or nothing and an undo puts everything back, for a master
  and for a site admin on each side.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.ThemeShop

  alias MishkaAutomation.{Theme, ThemeImport}
  alias MishkaCmsCore.Helpers

  alias MishkaCmsCore.Runtime.{
    Component,
    ErrorPage,
    HeadCode,
    JsHook,
    Layout,
    Page,
    Redirect,
    Stylesheet,
    Translation
  }

  @moduletag :capture_log
  @areas for area <- ~w(stylesheet js_hook component layout error_page redirect translation page),
             do: "admin:dashboard:runtime:#{area}"

  # The core builds each stylesheet with Tailwind, whose program is fetched once.
  setup_all do
    if not File.exists?(Tailwind.bin_path()), do: Tailwind.install()
    :ok
  end

  setup do
    master = create_user_with_permissions!(["*"])
    here = site!("here")
    there = site!("there")

    %{
      master: master,
      here: here,
      there: there,
      theme: theme!(here, master),
      logo: picture!(there, "logo")
    }
  end

  defp exported!(ctx, actor \\ nil, opts \\ []) do
    {:ok, bundle} = Theme.export(ctx.here.id, actor || ctx.master, opts)
    # As it travels: JSON, out of one server and into another.
    bundle |> JSON.encode!() |> JSON.decode!()
  end

  defp published!(ctx, bundle, actor \\ nil) do
    actor = actor || ctx.master
    {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, actor, bundle)
    {:ok, said} = Theme.publish(ctx.there.id, actor, id)
    said
  end

  defp refusal({:error, sentence}), do: unmarked(sentence)

  defp value(site, resource, name, field), do: resource |> row(site, name) |> Map.fetch!(field)

  defp again(:content), do: "export default { mounted() { this.el.dataset.on = 2 } }"
  defp again(:priority), do: 7
  defp again(:template), do: "<p>Changed once more</p>"

  defp count(resource, site),
    do: resource |> Ash.Query.set_tenant(site.id) |> Ash.count!(authorize?: false)

  defp everything(site),
    do:
      for(
        resource <- [
          Component,
          ErrorPage,
          HeadCode,
          JsHook,
          Layout,
          Page,
          Redirect,
          Stylesheet,
          Translation
        ],
        do: {resource, count(resource, site)}
      )

  describe "the bundle" do
    test "holds every part with its links by name and nothing of its site", ctx do
      bundle = exported!(ctx)
      text = JSON.encode!(bundle)

      assert %{"format" => "mishka.theme", "version" => 1, "media" => ["logo"]} = bundle
      assert bundle["left_out"] == []

      assert for({part, [_one | _more]} <- bundle["parts"], do: part) |> Enum.sort() ==
               ~w(components error_pages head_code js_hooks layouts pages redirects stylesheets translations)

      assert [
               %{"name" => "home", "links" => %{"layout" => "main", "language_of" => nil}},
               %{"name" => "home-fr", "links" => %{"layout" => "main", "language_of" => "home"}}
             ] = bundle["parts"]["pages"]

      for {_name, %{id: id}} <- ctx.theme, do: refute(text =~ id)
      refute text =~ ctx.here.id
      refute text =~ ctx.here.host
      refute text =~ ctx.theme.layout.preview_token
      refute text =~ "signature"
      assert get_in(bundle, ["from", "site"]) == ctx.here.name
    end

    test "leaves out what looks like a secret or holds an id of the site, and names it", ctx do
      key = "sk_" <> "live_" <> String.duplicate("a1B2", 8)

      create_component!(
        site_id: ctx.here.id,
        name: "with-key",
        template: ~s(<p data-token="#{key}">x</p>)
      )

      create_component!(
        site_id: ctx.here.id,
        name: "with-extra",
        template: "<p>fine</p>",
        extra: %{"seen" => ctx.here.id, "wide" => true, "nested" => %{"api_key" => "abcdefgh12"}}
      )

      bundle = exported!(ctx, nil, parts: ["components"])
      refute JSON.encode!(bundle) =~ key

      assert ["brand-bar", "with-extra"] = Enum.map(bundle["parts"]["components"], & &1["name"])
      kept = Enum.find(bundle["parts"]["components"], &(&1["name"] == "with-extra"))
      assert kept["fields"]["extra"] == %{"wide" => true}
      assert Enum.sort(kept["left_out"]) == ["extra.nested", "extra.seen"]

      assert Enum.sort_by(bundle["left_out"], &{&1["name"], &1["field"]}) == [
               %{
                 "part" => "components",
                 "name" => "with-extra",
                 "field" => "extra.nested",
                 "why" => "It looks like a secret."
               },
               %{
                 "part" => "components",
                 "name" => "with-extra",
                 "field" => "extra.seen",
                 "why" => "It holds an id of that site."
               },
               %{
                 "part" => "components",
                 "name" => "with-key",
                 "why" => "It looks like a secret."
               }
             ]
    end

    test "holds nothing for a person the core lets read nothing", ctx do
      visitor = create_user_with_permissions!([], site_id: ctx.here.id)
      stranger = create_user_with_permissions!(["*"], site_id: ctx.there.id)

      for person <- [visitor, stranger] do
        bundle = exported!(ctx, person)
        assert [] == Enum.concat(Map.values(bundle["parts"]))
        refute JSON.encode!(bundle) =~ "brand"
      end

      left =
        for %{"part" => part, "why" => why} <- exported!(ctx, visitor)["left_out"],
            do: {part, why}

      assert {"pages", "You may not read this part on this site."} in left
    end

    test "is taken part by part and by names", ctx do
      bundle = exported!(ctx, nil, parts: ["pages"], names: ["home"])
      assert %{"pages" => [%{"name" => "home"}]} = bundle["parts"]
      assert map_size(bundle["parts"]) == 1

      assert "There is no part plugins. The parts are stylesheets, " <> _parts =
               ctx.here.id |> Theme.export(ctx.master, parts: ["plugins"]) |> refusal()
    end
  end

  describe "the comparison" do
    test "names each change, writes nothing, and says what is the same", ctx do
      before = everything(ctx.there)
      bundle = exported!(ctx)

      assert {:ok, %{"counts" => counts, "items" => items, "missing_components" => []} = said} =
               Theme.compare(ctx.there.id, ctx.master, bundle)

      assert counts == %{"create" => 10, "update" => 0, "same" => 0, "blocked" => 0}
      assert %{"part" => "pages", "name" => "home-fr", "change" => "create"} in items

      assert %{"name" => "languages", "there" => ["en", "fr"], "same" => true} =
               hd(said["settings"])

      assert everything(ctx.there) == before
      assert Ash.count!(ThemeImport, authorize?: false) == 0

      assert {:ok, %{"counts" => %{"same" => 10}, "items" => [], "same" => same}} =
               Theme.compare(ctx.here.id, ctx.master, bundle)

      assert same["pages"] == ["home", "home-fr"]
    end

    test "says why an item cannot be written here", ctx do
      create_page!(site_id: ctx.there.id, name: "other", path: "/welcome")
      {:ok, _gone} = Ash.destroy(ctx.logo, authorize?: false, return_destroyed?: true)

      bundle = exported!(ctx, nil, parts: ["components", "pages"])
      assert {:ok, %{"items" => items}} = Theme.compare(ctx.there.id, ctx.master, bundle)
      why = Map.new(items, &{&1["name"], &1["why"]})

      assert why["brand-bar"] =~ "Its files are not in this site's Media: logo."
      assert why["home"] == "other already has the path /welcome on this site."
      assert why["home-fr"] == "Its layout main is not on this site and not in the theme."

      assert "Nothing was imported: 3 items cannot be written here." <> _names =
               refusal(Theme.bring(ctx.there.id, ctx.master, bundle))

      assert {:ok, %{"import_id" => nil}} =
               Theme.bring(ctx.there.id, ctx.master, bundle, leave_blocked: true)
    end

    test "says what the core checks only as it writes, before a person is asked", ctx do
      # A page from before the core's rule: it answers every language on a path without :lang.
      Ash.Seed.update!(ctx.theme.home, %{extra: %{"serves_all_languages" => true}})
      page!(ctx.here, ctx.theme.layout, %{name: "about", path: "/about", title: "About"})

      page!(ctx.there, create_layout!(site_id: ctx.there.id), %{
        name: "about-us",
        path: "/:lang/about",
        title: "Us"
      })

      bundle = exported!(ctx)
      assert {:ok, %{"items" => items}} = Theme.compare(ctx.there.id, ctx.master, bundle)
      why = Map.new(items, &{&1["name"], &1["why"]})
      assert why["home"] =~ "Only a path with :lang in it can answer every language."
      assert why["home-fr"] == "Its language_of home cannot be written here."
      assert why["main"] == nil

      assert {:ok, %{"import_id" => id}} =
               Theme.bring(ctx.there.id, ctx.master, bundle, leave_blocked: true)

      assert {:ok, %{"state" => "published"}} = Theme.publish(ctx.there.id, ctx.master, id)
      assert row(Page, ctx.there, "home") == nil
    end

    test "an agent's bundle brings no Elixir, and no template the core would refuse", ctx do
      for {name, fields} <- [
            {"with-helper",
             %{
               template: "<p>x</p>",
               helpers: [%{name: "now", args: "", code: "DateTime.utc_now()"}]
             }},
            {"runs-code", %{template: ~s(<p>{System.get_env("HOME"\)}</p>)}},
            {"has-script", %{template: "<script>alert(1)</script>"}}
          ],
          do: create_component!([site_id: ctx.here.id, name: name] ++ Keyword.new(fields))

      bundle = exported!(ctx, nil, parts: ["components"])
      assert {:ok, %{"items" => items}} = Theme.compare(ctx.there.id, ctx.master, bundle)

      assert %{"create" => ["brand-bar"], "blocked" => blocked} =
               Enum.group_by(items, & &1["change"], & &1["name"])

      assert Enum.sort(blocked) == ["has-script", "runs-code", "with-helper"]
      for %{"change" => "blocked", "why" => why} <- items, do: assert(byte_size(why) > 20)
    end
  end

  describe "an attribute whose default is empty" do
    setup ctx do
      declared = [
        %{name: "testid", type: "string", opts: %{"default" => nil}},
        %{name: "label", type: "string", opts: %{}}
      ]

      create_component!(
        site_id: ctx.here.id,
        name: "tag-empty",
        template: "<p data-testid={@testid}>{@label}</p>",
        attrs: declared,
        slots: [],
        helpers: []
      )

      :ok
    end

    test "keeps it on the other site, and is the same component there", ctx do
      bundle = exported!(ctx, nil, parts: ["components"], names: ["tag-empty"])
      published!(ctx, bundle)

      assert [%{opts: %{"default" => nil}}, %{opts: opts}] =
               value(ctx.there, Component, "tag-empty", :attrs)

      assert opts == %{}

      assert {:ok, %{"items" => [], "same" => %{"components" => ["tag-empty"]}}} =
               Theme.compare(ctx.there.id, ctx.master, bundle)
    end

    test "is offered again to a site it reached without it", ctx do
      bundle = exported!(ctx, nil, parts: ["components"], names: ["tag-empty"])
      published!(ctx, bundle)

      Component
      |> row(ctx.there, "tag-empty")
      |> Ash.update!(
        %{attrs: for(name <- ["testid", "label"], do: %{name: name, type: "string", opts: %{}})},
        tenant: ctx.there.id,
        authorize?: false
      )

      assert {:ok, %{"items" => [%{"change" => "update"}]}} =
               Theme.compare(ctx.there.id, ctx.master, bundle)

      published!(ctx, bundle)

      assert [%{opts: %{"default" => nil}}, _label] =
               value(ctx.there, Component, "tag-empty", :attrs)
    end
  end

  describe "what calls a component the other site lacks" do
    setup ctx do
      call = fn name -> ~s(<.component component_name="#{name}" site="#{ctx.here.name}" />) end

      for {name, calls} <- [{"tag-list", "tag-cloud"}, {"tag-page", "tag-list"}],
          do:
            create_component!(
              site_id: ctx.here.id,
              name: name,
              template: "<div>#{call.(calls)}</div>",
              attrs: [],
              slots: [],
              helpers: []
            )

      :ok
    end

    test "is held back with it, and the card says so before a person says yes", ctx do
      bundle = exported!(ctx)
      assert {:ok, %{"items" => items} = said} = Theme.compare(ctx.there.id, ctx.master, bundle)

      why =
        for %{"change" => "blocked"} = item <- items, into: %{}, do: {item["name"], item["why"]}

      assert said["missing_components"] == ["tag-cloud"]
      assert why["tag-list"] =~ "It calls tag-cloud, which is not on this site"
      assert why["tag-page"] =~ "It calls tag-list, which is not on this site"
      assert map_size(why) == 2

      {:ok, %{"import_id" => id}} =
        Theme.bring(ctx.there.id, ctx.master, bundle, leave_blocked: true)

      {:ok, brought} = Theme.fetch(ctx.there.id, ctx.master, id)
      card = brought |> Theme.card(:publish) |> unmarked()
      assert card =~ "Left out, and not on the site after it: 2."
      assert card =~ "tag-list: It calls tag-cloud"
      refute card =~ "Components, new: brand-bar, tag"
    end

    test "is not held back once the site has the component", ctx do
      create_component!(
        site_id: ctx.there.id,
        name: "tag-cloud",
        template: "<p>Tags</p>",
        attrs: [],
        slots: [],
        helpers: []
      )

      assert {:ok, %{"counts" => %{"blocked" => 0}, "missing_components" => []}} =
               Theme.compare(ctx.there.id, ctx.master, exported!(ctx))
    end

    test "is still named after more came into the same import", ctx do
      leave = [leave_blocked: true]
      first = exported!(ctx, nil, parts: ["components"])
      {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, first, leave)

      more = exported!(ctx, nil, parts: ["stylesheets"])
      add = [import_id: id] ++ leave
      assert {:ok, said} = Theme.bring(ctx.there.id, ctx.master, more, add)
      assert said["counts"]["blocked"] == 2

      left = for %{"change" => "blocked", "name" => name} <- said["items"], do: name
      assert Enum.sort(left) == ["tag-list", "tag-page"]

      # Brought again with what it needs, it is left out no longer.
      create_component!(
        site_id: ctx.there.id,
        name: "tag-cloud",
        template: "<p>Tags</p>",
        attrs: [],
        slots: [],
        helpers: []
      )

      add = [import_id: said["import_id"]] ++ leave
      assert {:ok, said} = Theme.bring(ctx.there.id, ctx.master, first, add)
      assert said["counts"]["blocked"] == 0
    end
  end

  describe "piece by piece" do
    defp pieces(ctx, last, most, taken) do
      {:ok, {piece, next}} = Theme.export(ctx.here.id, ctx.master, after: last, most: most)
      assert piece |> JSON.encode!() |> byte_size() <= most
      if next, do: pieces(ctx, next, most, [piece | taken]), else: Enum.reverse([piece | taken])
    end

    test "nothing is missing, and no piece needs a later one", ctx do
      assert [_first, _second, _third | _more] = pieces = pieces(ctx, "", 1_500, [])

      names = fn bundle ->
        for {part, items} <- bundle["parts"], item <- items, do: {part, item["name"]}
      end

      whole = ctx |> exported!() |> names.() |> Enum.sort()
      assert pieces |> Enum.flat_map(names) |> Enum.sort() == whole

      id =
        Enum.reduce(pieces, nil, fn piece, id ->
          {:ok, %{"import_id" => id}} =
            Theme.bring(ctx.there.id, ctx.master, piece, import_id: id)

          id
        end)

      assert {:ok, %{"items" => items}} = Theme.publish(ctx.there.id, ctx.master, id)
      assert length(items) == length(whole)
    end

    test "one that no longer finds its place, or an item bigger than a piece, is said", ctx do
      gone = Theme.export(ctx.here.id, ctx.master, after: "pages/gone", most: 1_500)
      assert refusal(gone) =~ "it has no pages/gone. Begin again"

      small = Theme.export(ctx.here.id, ctx.master, after: "", most: 200)
      assert refusal(small) =~ "alone is"
    end
  end

  describe "a publish" do
    test "writes the whole theme, and the pages of the two sites are the same", ctx do
      said = published!(ctx, exported!(ctx))
      assert %{"state" => "published", "items" => items} = said
      assert length(items) == 10

      page = row(Page, ctx.there, "home")
      french = row(Page, ctx.there, "home-fr")
      assert page.layout_id == row(Layout, ctx.there, "main").id
      assert page.language_group_id == page.id and french.language_group_id == page.id

      for name <- ["home", "home-fr"] do
        ours =
          ctx.there
          |> visit(name)
          |> String.replace(Helpers.site_url(ctx.there.host, ""), "https://#{ctx.here.host}")
          |> String.replace(ctx.logo.relative_path, ctx.theme.picture.relative_path)

        assert ours == visit(ctx.here, name)
        assert ours =~ "/shop"
      end

      assert row(Stylesheet, ctx.there, "brand").content =~ ctx.logo.relative_path
      assert %{published: true} = row(HeadCode, ctx.there, "Counter")

      # What was copied reads as the same row, so a second copy changes nothing.
      assert {:ok, %{"import_id" => nil, "counts" => %{"same" => 10}}} =
               Theme.bring(ctx.there.id, ctx.master, exported!(ctx))
    end

    test "changes only the fields that differ, and keeps what the bundle could not say", ctx do
      create_component!(
        site_id: ctx.there.id,
        name: "brand-bar",
        template: "<p>before</p>",
        extra: %{"own" => ctx.there.id, "wide" => false}
      )

      ctx.theme.component
      |> Ash.Changeset.for_update(:update, %{extra: %{"own" => ctx.here.id, "wide" => true}},
        tenant: ctx.here.id,
        authorize?: false
      )
      |> Ash.update!()

      bundle = exported!(ctx, nil, parts: ["components"])

      assert {:ok, %{"items" => [%{"change" => "update", "fields" => fields}]}} =
               Theme.compare(ctx.there.id, ctx.master, bundle)

      assert "template" in fields and "extra" in fields
      published!(ctx, bundle)

      assert %{extra: %{"own" => own, "wide" => true}} = row(Component, ctx.there, "brand-bar")
      assert own == ctx.there.id
    end

    test "is refused whole when the site changed since the import", ctx do
      create_layout!(site_id: ctx.there.id, name: "main", path: "/main", template: "<p>old</p>")
      {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, exported!(ctx))
      before = everything(ctx.there)

      Layout
      |> row(ctx.there, "main")
      |> Ash.Changeset.for_update(:update, %{template: "<p>newer</p>"},
        tenant: ctx.there.id,
        authorize?: false
      )
      |> Ash.update!()

      assert "Changed on this site since the theme was imported" <> rest =
               refusal(Theme.publish(ctx.there.id, ctx.master, id))

      assert rest =~ "main (Layouts)"
      assert everything(ctx.there) == before
      assert row(Layout, ctx.there, "main").template == "<p>newer</p>"
    end

    test "writes nothing at all when one item is refused", ctx do
      {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, exported!(ctx))
      before = everything(ctx.there)

      # The site stops publishing French after the import: the core refuses the French word.
      {:ok, _} = MishkaCmsCore.Settings.put("site.languages", ["en"], site_id: ctx.there.id)
      jobs = MishkaAutomation.Repo.aggregate(Oban.Job, :count)

      said = refusal(Theme.publish(ctx.there.id, ctx.master, id))
      # The item, the core's own reason and what became of the rest, in words an agent can use.
      assert said =~ ~r/\ATranslations fr Buy now: .*language.* Nothing was changed\.\z/is
      refute said =~ ~r/%\{|\[|unexpected error|Tool execution/
      assert everything(ctx.there) == before
      assert MishkaAutomation.Repo.aggregate(Oban.Job, :count) == jobs
      assert {:ok, %{state: :held}} = Theme.fetch(ctx.there.id, ctx.master, id)
    end

    test "names the page the core refuses as it writes it", ctx do
      {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, exported!(ctx))
      layout = create_layout!(site_id: ctx.there.id)
      page!(ctx.there, layout, %{name: "late", path: "/:lang/welcome", title: "Late"})

      said = refusal(Theme.publish(ctx.there.id, ctx.master, id))
      assert said =~ ~r/\APages home: .*already answers at.* Nothing was changed\.\z/
      assert row(Page, ctx.there, "home") == nil
    end

    test "a large theme comes in several calls and is published as one", ctx do
      {:ok, %{"import_id" => id}} =
        Theme.bring(
          ctx.there.id,
          ctx.master,
          exported!(ctx, nil, parts: ["components", "layouts"])
        )

      rest = exported!(ctx, nil, parts: ["pages", "stylesheets"])

      {:ok, %{"import_id" => both}} =
        Theme.bring(ctx.there.id, ctx.master, rest, import_id: id)

      # An import never changes under the card a person approves: the first one is gone.
      assert "This site has no such import." =
               refusal(Theme.publish(ctx.there.id, ctx.master, id))

      id = both

      assert {:ok, %{"items" => items}} = Theme.publish(ctx.there.id, ctx.master, id)

      assert Enum.map(items, & &1["part"]) ==
               ~w(stylesheets components layouts pages pages)

      assert "This import is published already." =
               refusal(Theme.publish(ctx.there.id, ctx.master, id))

      assert "This import is published already." =
               refusal(Theme.bring(ctx.there.id, ctx.master, rest, import_id: id))
    end
  end

  describe "who" do
    test "a site admin copies as far as they may write on the other site", ctx do
      from = create_user_with_permissions!(@areas, site_id: ctx.here.id)
      bundle = ctx |> exported!(from) |> pop_in(["parts", "head_code"]) |> elem(1)

      admin = create_user_with_permissions!(@areas, site_id: ctx.there.id)
      assert %{"state" => "published"} = published!(ctx, bundle, admin)
      assert row(Page, ctx.there, "home").layout_id == row(Layout, ctx.there, "main").id

      # What only a master writes is blocked for them, and named.
      assert {:ok, %{"items" => [%{"part" => "head_code", "change" => "blocked"}]}} =
               Theme.compare(ctx.there.id, admin, exported!(ctx))
    end

    test "one without the right to a part is refused, and nothing is written", ctx do
      few =
        create_user_with_permissions!(["admin:dashboard:runtime:layout"], site_id: ctx.there.id)

      before = everything(ctx.there)

      bundle = exported!(ctx, nil, parts: ["layouts", "pages"])
      said = refusal(Theme.bring(ctx.there.id, few, bundle))

      assert said =~ "Pages home: You may not change this part on this site."
      assert everything(ctx.there) == before
    end

    test "a person of another site reaches neither the rows nor an import", ctx do
      stranger = create_user_with_permissions!(@areas, site_id: ctx.here.id)
      bundle = exported!(ctx, nil, parts: ["stylesheets"])
      {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, bundle)

      assert "This site has no such import." = refusal(Theme.publish(ctx.there.id, stranger, id))

      assert "This site has no such import." =
               refusal(Theme.publish(ctx.here.id, ctx.master, id))

      assert {:error, _refused} = Theme.bring(ctx.there.id, stranger, bundle)
      assert count(Layout, ctx.there) == 0

      colleague = create_user_with_permissions!(@areas, site_id: ctx.there.id)

      assert "This site has no such import." =
               refusal(Theme.publish(ctx.there.id, colleague, id))
    end
  end

  describe "an undo" do
    test "removes what the import made and puts back what it changed", ctx do
      create_layout!(site_id: ctx.there.id, name: "main", path: "/main", template: "<p>old</p>")

      Stylesheet
      |> Ash.Changeset.for_create(:create, %{name: "brand", content: "p{}"},
        tenant: ctx.there.id,
        authorize?: false
      )
      |> Ash.create!()

      before = everything(ctx.there)
      %{"import_id" => id} = published!(ctx, exported!(ctx))
      refute everything(ctx.there) == before

      assert {:ok, %{"state" => "undone"}} = Theme.undo(ctx.there.id, ctx.master, id)
      assert everything(ctx.there) == before
      assert row(Layout, ctx.there, "main").template == "<p>old</p>"
      assert row(Stylesheet, ctx.there, "brand").content == "p{}"

      assert "This import was undone." <> _again =
               refusal(Theme.undo(ctx.there.id, ctx.master, id))

      # The same theme can come again.
      assert %{"state" => "published"} = published!(ctx, exported!(ctx))
    end

    test "puts back several rows of one part, each to what it was", ctx do
      published!(ctx, exported!(ctx))

      rows = [
        {Page, "home", :template},
        {Page, "home-fr", :template},
        {Layout, "main", :template},
        {ErrorPage, "errors", :priority},
        {JsHook, "ticker", :content},
        {Component, "brand-bar", :template}
      ]

      kept = for {resource, name, field} <- rows, do: value(ctx.there, resource, name, field)

      for {resource, name, field} <- rows do
        resource
        |> row(ctx.here, name)
        |> Ash.Changeset.for_update(:update, %{field => again(field)},
          tenant: ctx.here.id,
          authorize?: false
        )
        |> Ash.update!()
      end

      assert %{"import_id" => id, "items" => items} = published!(ctx, exported!(ctx))
      assert Enum.frequencies_by(items, & &1["change"]) == %{"update" => 6}

      for {resource, name, field} <- rows,
          do: assert(value(ctx.there, resource, name, field) == again(field))

      assert {:ok, %{"state" => "undone"}} = Theme.undo(ctx.there.id, ctx.master, id)

      assert kept ==
               for({resource, name, field} <- rows, do: value(ctx.there, resource, name, field))
    end

    test "is refused whole when a row was changed since, or is used by another", ctx do
      %{"import_id" => id} = published!(ctx, exported!(ctx))
      after_it = everything(ctx.there)
      layout = row(Layout, ctx.there, "main")
      later = page!(ctx.there, layout, %{name: "later", path: "/later", title: "Later"})

      assert "These use a part the theme brought" <> rest =
               refusal(Theme.undo(ctx.there.id, ctx.master, id))

      assert rest =~ "later (Pages)"
      Ash.destroy!(later, tenant: ctx.there.id, authorize?: false)

      Component
      |> row(ctx.there, "brand-bar")
      |> Ash.Changeset.for_update(:update, %{description: "Mine now"},
        tenant: ctx.there.id,
        authorize?: false
      )
      |> Ash.update!()

      assert "Changed since the theme was published" <> rest =
               refusal(Theme.undo(ctx.there.id, ctx.master, id))

      assert rest =~ "brand-bar (Components)"
      assert everything(ctx.there) == after_it
    end
  end

  describe "how much it costs" do
    test "an export, and a comparison of what is the same, ask as much for ten pages as for two",
         ctx do
      bundle = exported!(ctx)
      published!(ctx, bundle)
      cost = fn fun -> fun |> queries() |> elem(1) |> length() end
      export = fn -> Theme.export(ctx.here.id, ctx.master) end
      compare = fn bundle -> fn -> Theme.compare(ctx.there.id, ctx.master, bundle) end end

      # The first of each keeps what the node reads once.
      for fun <- [export, compare.(bundle)], do: fun.()
      few = {cost.(export), cost.(compare.(bundle))}

      for at <- 1..8,
          do:
            page!(ctx.here, ctx.theme.layout, %{
              name: "more-#{at}",
              path: "/more-#{at}",
              title: "More #{at}"
            })

      more = exported!(ctx)
      assert length(more["parts"]["pages"]) == 10
      published!(ctx, more)

      assert {cost.(export), cost.(compare.(more))} == few
      assert {:ok, %{"items" => []}} = compare.(more).()
    end
  end

  test "an import nobody published goes after 7 days, a published one after 90", ctx do
    {:ok, %{"import_id" => id}} = Theme.bring(ctx.there.id, ctx.master, exported!(ctx))
    {:ok, held} = Theme.fetch(ctx.there.id, ctx.master, id)

    swept = fn row, days ->
      ThemeImport
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
      |> Ash.Query.filter_input(id: row.id)
      |> Ash.Query.do_filter(AshOban.Info.oban_trigger(ThemeImport, :sweep).where)
      |> then(fn query ->
        Ecto.Adapters.SQL.query!(
          MishkaAutomation.Repo,
          "UPDATE mishka_automation_theme_imports SET updated_at = now() - make_interval(days => $1)",
          [days]
        )

        Ash.exists?(query)
      end)
    end

    refute swept.(held, 6)
    assert swept.(held, 8)
    {:ok, _published} = Theme.publish(ctx.there.id, ctx.master, id)
    refute swept.(held, 89)
    assert swept.(held, 91)
  end
end
