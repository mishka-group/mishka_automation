# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageComponents do
  @moduledoc """
  The components a page of a site may place, for an agent (#412, the hub's `components.find`): found by
  words, each with the call that places it, its attributes and its slots.

  They are read as the page editor reads its palette: the site's own components and the ones every site
  shares, those that are switched on, and the site's own before a shared one of the same name. The call
  is the palette's too (`MishkaCmsBuilder.PaletteEntry.template/3`), with what the component needs to be
  drawn.

  An answer holds the three that fit best, in at most 12,000 letters, and the names of the others:

    * `name`, `what` it is and whether it is the site's `own`;
    * `call`, HEEx an `insert` of `builder:document:apply` takes;
    * `attributes`: each `name`, its `type` when it is no text, whether it is `needed`, its `default`,
      its `choices` and its `help`. Past thirty the rest are named in `more`;
    * `slots`: what goes between its tags as `<:name>`, and `inner_block` for what goes there plainly.

  Two queries: the names, then the ones it tells.
  """

  require Ash.Query

  alias MishkaAutomation.Builder.{Fitting, Pictures}
  alias MishkaCmsBuilder.PaletteEntry
  alias MishkaCmsCore.EveryPage
  alias MishkaCmsCore.Runtime.Authoring.Inspector
  alias MishkaCmsCore.Runtime.Component
  alias MishkaCmsCore.Runtime.States.SiteState

  @tool "components.find"
  @told 3
  @letters 12_000
  @attributes 30
  @help 120
  @named 120

  @doc "The hub's tool that finds a component."
  @spec tool() :: String.t()
  def tool, do: @tool

  @doc "The components that fit `words`, best first, or the names alone without them. See the moduledoc."
  @spec search(String.t() | nil, Pictures.ctx()) :: {:ok, map()} | {:error, term()}
  def search(text, ctx) do
    with {:ok, rows} <- named(ctx),
         fitting = fitting(rows, text),
         {:ok, components} <- fitting |> Enum.take(@told) |> whole(ctx) do
      told = Enum.map(components, &told(&1, ctx))

      {:ok,
       %{
         components: within(told, []),
         others: others(rows, fitting, components),
         note: note(components, rows)
       }}
    end
  end

  @doc "The attributes each of the components `names` takes, by its name. No query for no names."
  @spec declared([String.t()], Pictures.ctx()) :: %{String.t() => [String.t()]}
  def declared([], _ctx), do: %{}

  def declared(names, ctx) do
    ctx
    |> of_site()
    |> Ash.Query.filter(name in ^names)
    |> Ash.Query.select([:name, :template, :attrs, :site_id])
    |> EveryPage.read()
    |> case do
      # The site's own is last, and stands.
      {:ok, rows} -> rows |> Enum.reverse() |> Map.new(&{&1.name, takes(&1)})
      {:error, _refused} -> %{}
    end
  end

  defp takes(component),
    do: Enum.map(Inspector.attrs(component) ++ Inspector.rest_attrs(component), &Inspector.name/1)

  defp named(ctx) do
    ctx
    |> of_site()
    |> Ash.Query.select([:id, :name, :description, :type, :site_id])
    |> Ash.Query.load([:label])
    |> EveryPage.read()
    |> case do
      {:ok, rows} -> {:ok, Enum.uniq_by(rows, & &1.name)}
      {:error, error} -> {:error, error}
    end
  end

  # A master names the site it is on; a site user reads its own, whatever is named.
  defp of_site(%{actor: actor, site_id: site_id}) do
    {args, tenant} =
      case actor do
        %{site_id: "" <> own} -> {%{}, own}
        _master -> {%{site_id: site_id}, nil}
      end

    Component
    |> Ash.Query.for_read(:for_tenant_with_globals, args, actor: actor, tenant: tenant)
    |> Ash.Query.filter(active == true)
    |> Ash.Query.sort(site_id: :asc_nils_last, name: :asc)
  end

  # One the words name, then the site's own that fit, then the shared ones.
  defp fitting(_rows, text) when text in [nil, ""], do: []

  defp fitting(rows, text) do
    names = Regex.split(~r/[\s,;"'`]+/, String.downcase(text), trim: true)
    {exact, rows} = Enum.split_with(rows, &(String.downcase(&1.name) in names))

    {own, shared} =
      rows
      |> Fitting.best(Fitting.words(text), &words/1)
      |> then(&if(Fitting.words(text) == [], do: [], else: &1))
      |> Enum.split_with(& &1.site_id)

    exact ++ own ++ shared
  end

  defp words(component),
    do: {component.name, Enum.join([component.label, component.type, component.description], " ")}

  defp whole([], _ctx), do: {:ok, []}

  defp whole(rows, ctx) do
    ids = Enum.map(rows, & &1.id)

    ctx
    |> of_site()
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([
      :id,
      :name,
      :description,
      :type,
      :template,
      :attrs,
      :slots,
      :helpers,
      :stateful,
      :site_id
    ])
    |> Ash.Query.load([:label, :furnishing, :form_meta])
    |> EveryPage.read()
    |> case do
      {:ok, found} -> {:ok, Enum.sort_by(found, &Enum.find_index(ids, fn id -> id == &1.id end))}
      {:error, error} -> {:error, error}
    end
  end

  defp told(component, ctx) do
    choices = Inspector.features(component)
    attributes = component |> Inspector.attrs() |> Enum.sort_by(&(not Inspector.required?(&1)))
    {told, more} = Enum.split(attributes, @attributes)

    %{
      name: component.name,
      what: cut(component.description),
      own: is_binary(component.site_id),
      call: call(component, ctx),
      attributes: Enum.map(told, &attribute(&1, choices)),
      more: Enum.map(more, &Inspector.name/1),
      slots: Enum.map(Inspector.slots(component), &slot/1)
    }
    |> without_nothing()
  end

  @doc "The call that places `component`, as the palette does: a site's own by the site's name, a shared one by \"Global\"."
  @spec call(map(), map()) :: String.t()
  def call(component, ctx) do
    PaletteEntry.template(
      %{
        name: component.name,
        label: component.label,
        type: component.type,
        template: component.template,
        attrs: component.attrs || [],
        slots: component.slots || [],
        reads: PaletteEntry.reads(component),
        features: Inspector.features(component),
        furnishing: component.furnishing,
        form: component.form_meta,
        global?: is_nil(component.site_id),
        stateful?: component.stateful == true
      },
      site_name(ctx.site_id)
    )
  end

  @doc "The name of the site `site_id`, which a call names it by."
  @spec site_name(String.t() | nil) :: String.t() | nil
  def site_name(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _gone -> nil
    end
  end

  defp attribute(attr, choices) do
    name = Inspector.name(attr)
    type = Inspector.type(attr)

    without_nothing(%{
      name: name,
      type: if(type != "string", do: type),
      needed: Inspector.required?(attr) || nil,
      default: plain(Inspector.default(attr)),
      choices: choices[name],
      help: attr |> Inspector.doc() |> cut()
    })
  end

  defp slot(slot) do
    without_nothing(%{
      name: Inspector.name(slot),
      needed: Inspector.required?(slot) || nil,
      help: slot |> Inspector.doc() |> cut()
    })
  end

  defp plain(value) when is_binary(value) or is_number(value) or is_boolean(value), do: value
  defp plain(_none_or_a_list), do: nil

  defp without_nothing(map),
    do: Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)

  defp cut(text) when is_binary(text) do
    text = text |> String.split() |> Enum.join(" ")
    if String.length(text) > @help, do: String.slice(text, 0, @help) <> "…", else: text
  end

  defp cut(_none), do: nil

  # The best one is told whatever its size, the others while they fit.
  defp within([], told), do: Enum.reverse(told)
  defp within([first | rest], []), do: within(rest, [first])

  defp within([next | rest], told) do
    size = [next | told] |> JSON.encode!() |> String.length()
    if size > @letters, do: Enum.reverse(told), else: within(rest, [next | told])
  end

  # The ones that fit too, then the site's own, then the rest, by their names alone.
  defp others(rows, fitting, told) do
    told = MapSet.new(told, & &1.name)

    (fitting ++ rows)
    |> Enum.map(& &1.name)
    |> Enum.uniq()
    |> Enum.reject(&(&1 in told))
    |> Enum.take(@named)
  end

  defp note([], []), do: "The site has no component to place."

  defp note([], _rows),
    do: "No component has these words. Call again with a name of others to read that one."

  defp note(_told, _rows),
    do:
      "Insert the call with your own words and attributes, and with pictures of media.find in place of its samples, or none. Name one of others to read it. A list is written as an expression: items={[%{title: \"One\"}]}."
end
