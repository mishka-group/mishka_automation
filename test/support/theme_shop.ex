# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.ThemeShop do
  @moduledoc """
  A site with a whole theme on it, for the tests of `MishkaAutomation.Theme` (#215): a stylesheet
  with its colours, a hook, a component with a picture, a layout that calls it, an error page, a
  redirect, head code, a translated word, and a home page in two languages. Every part names its
  site somewhere: the picture's address, the site's own address, and its name on the component call.
  """
  import MishkaCmsCore.Test.Factory

  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Runtime.{HeadCode, Page, Stylesheet, Translation}

  @doc "A site with English and French, its host its own."
  @spec site!(String.t()) :: struct()
  def site!(name) do
    unique = "#{name}#{System.unique_integer([:positive])}"
    create_site_in!(["en", "fr"], name: unique, host: "#{unique}.test")
  end

  @doc "The picture `name` in the Media of `site`."
  @spec picture!(struct(), String.t()) :: struct()
  def picture!(site, name),
    do:
      create_media!(
        site_id: site.id,
        name: name,
        relative_path:
          "/uploads/#{site.id}/media/brand/#{System.unique_integer([:positive])}-#{name}.png"
      )

  @doc "Puts the whole theme on `site`, answered by part."
  @spec theme!(struct(), struct()) :: map()
  def theme!(site, master) do
    picture = picture!(site, "logo")

    stylesheet =
      write!(Stylesheet, site, %{
        name: "brand",
        kind: :theme,
        content: ":root{--brand:#123456}\n.hero{background:url(#{picture.relative_path})}"
      })

    hook =
      create_js_hook!(
        site_id: site.id,
        name: "ticker",
        content: "export default { mounted() { this.el.dataset.on = 1 } }"
      )

    component =
      create_component!(
        site_id: site.id,
        name: "brand-bar",
        template:
          ~s(<header class="hero"><img src="#{picture.relative_path}" alt="Logo" /><a href="https://#{site.host}/shop">Shop</a></header>),
        attrs: [],
        slots: [],
        helpers: []
      )

    layout =
      create_layout!(
        site_id: site.id,
        name: "main",
        path: "/main",
        template:
          ~s(<main id="frame"><.component component_name="brand-bar" site="#{site.name}" />{@inner_content}</main>)
      )

    home = page!(site, layout, %{name: "home", path: "/welcome", title: "Welcome"})

    french =
      page!(site, layout, %{
        name: "home-fr",
        path: "/bienvenue",
        title: "Bienvenue",
        language: "fr",
        language_group_id: home.id
      })

    %{
      picture: picture,
      stylesheet: stylesheet,
      hook: hook,
      component: component,
      layout: layout,
      home: home,
      french: french,
      error_page: create_error_page!(site_id: site.id, name: "errors"),
      redirect: create_redirect!(site_id: site.id, from_path: "/old", to: "/welcome"),
      head_code: head_code!(site, master),
      word: write!(Translation, site, %{key: "Buy now", language: "fr", value: "Acheter"})
    }
  end

  @doc "A page of `site` in `layout`."
  @spec page!(struct(), struct(), map()) :: struct()
  def page!(site, layout, fields) do
    ~s(<section id="hello"><h1>#{fields.title}</h1><a href="https://#{site.host}/shop">Shop</a></section>)
    |> then(&Map.merge(%{template: &1, layout_id: layout.id, content: %{}}, fields))
    |> Keyword.new()
    |> Keyword.put(:site_id, site.id)
    |> create_page!()
  end

  defp head_code!(site, master),
    do:
      HeadCode
      |> Ash.Changeset.for_create(
        :master_create,
        %{
          site_id: site.id,
          name: "Counter",
          code: ~s(<script defer src="https://count.example/c.js"></script>),
          origins: ["https://count.example"],
          published: true
        },
        actor: master
      )
      |> Ash.create!()

  defp write!(resource, site, fields),
    do:
      resource
      |> Ash.Changeset.for_create(:create, fields, tenant: site.id, authorize?: false)
      |> Ash.create!()

  @doc "The row of `resource` named `name` on `site`, nil for none."
  @spec row(module(), struct(), String.t()) :: struct() | nil
  def row(resource, site, name) do
    resource
    |> Ash.Query.for_read(:read, %{}, tenant: site.id, authorize?: false)
    |> Ash.Query.filter_input(name: name)
    |> Ash.read_one!()
  end

  @doc """
  What a visitor of the page `name` of `site` gets: its body inside its layout, each drawn by the
  runtime's own compiler.
  """
  @spec visit(struct(), String.t()) :: String.t()
  def visit(site, name) do
    page = Page |> row(site, name) |> Ash.load!(:layout, tenant: site.id, authorize?: false)
    bar = row(MishkaCmsCore.Runtime.Component, site, "brand-bar")
    call = ~s(<.component component_name="brand-bar" site="#{site.name}" />)

    # The bar is drawn where the layout calls it on this site by name.
    page.layout.template
    |> String.replace(call, bar.template)
    |> String.replace("{@inner_content}", page.template)
    |> LiveViewCompiler.render_template(%{})
  end
end
