# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Pictures do
  @moduledoc """
  The pictures of a site's media library for an agent that changes a page (#412): found by words
  (`search/2`, the hub's `media.find`), and written into the edits it sends (`fill/2`).

  ## A model writes no address

  A found picture is named `media:<id>`. An agent writes that in an edit of `builder:document:apply`
  where the address goes, and nothing else of it:

      <img src="media:0199c1e2-…" class="w-full rounded-xl" />

  `fill/2` reads the row as the person the call is for and writes what the page editor's own picker
  writes: `src`, `srcset`, `sizes`, `width` and `height`
  (`MishkaCmsCore.Runtime.Media.Derivatives.attributes/2`), and `alt` from the file's description, or
  its name while nobody described it. What the agent typed for one of those is dropped. On a component
  it is the address and those of them the component declares; anywhere else (a style, a link, an item of
  a list) the address alone. An id that is no picture of the site refuses the call with a sentence.

  ## Who may

  Whoever `media.find` is offered to (`allowed/1`): a holder of the media area's permission, as the hub
  asks of everybody. In the page editor's assistant the person who asks may do what they may do there by
  hand, so who picks a picture from the editor's Assets sheet finds and places one here too, without that
  permission (`by_hand?/2`, the one place of this rule). The hub's rules on the tool are judged after it, so
  "Never allowed" holds in both. Anyone else is told so, and nothing is placed.

  ## An address nobody gave

  `unknown/3` names the first picture of an edit that is neither in the document, nor in the words of
  the person, nor from the library: an address the model made up
  (`MishkaAutomation.Builder.AskedDocument` refuses it).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Builder.{Fitting, PageComponents, PictureSizes}
  alias MishkaAutomation.Guard.Clean
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.Scope
  alias MishkaCmsCore.Runtime.Authoring.Tree
  alias MishkaCmsCore.Runtime.Authoring.Tree.{Node, Serializer}
  alias MishkaCmsCore.Runtime.Media
  alias MishkaCmsCore.Runtime.Media.Derivatives

  @tool "media.find"
  @mark "media:"
  @uuid "[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}"
  @named Regex.compile!("media:(#{@uuid})", "i")
  @whole Regex.compile!("\\Amedia:(#{@uuid})\\z", "i")
  # An id by itself, and not a part of an address.
  @alone Regex.compile!("(?<![/=\\w.-])#{@uuid}(?![/\\w-])", "i")
  # Where an address begins, with something else for the id: a file's name. "Social media: …" is none.
  @misnamed Regex.compile!("(?:\\A|[\"'(])media:(?!#{@uuid})\\S", "i")
  # What the library says of a picture on an `<img>`, beside its address.
  @own ~w(srcset sizes width height alt)
  @id "data-node-id"
  # Found by words, then ranked; and how many of them are told.
  @read 60
  @told 8
  # A file's name may be kept as a slug, its ending with it.
  @ending ~r/[-._](?:png|jpe?g|webp|gif|avif|svg)\z/i
  @picture_file ~r/\.(?:png|jpe?g|webp|gif|avif|svg)(?:[?#]\S*)?\z/i
  @in_style ~r/url\(\s*['"]?([^'")\s]+)/i

  @typedoc "Who a call is for: the `:actor`, the `:site_id`, and the `:origin` of the run it comes from."
  @type ctx :: %{
          required(:actor) => map() | nil,
          required(:site_id) => String.t() | nil,
          optional(:origin) => map() | nil,
          optional(atom()) => term()
        }

  @doc "The hub's tool that finds a picture."
  @spec tool() :: String.t()
  def tool, do: @tool

  @doc "How an agent names the picture `id`."
  @spec mark(String.t()) :: String.t()
  def mark(id), do: @mark <> id

  @doc """
  The words of a picture: its description, or its file's name as words while nobody described it.

      iex> MishkaAutomation.Builder.Pictures.alt(%{description: " A red mug ", name: "mug.png"})
      "A red mug"
      iex> MishkaAutomation.Builder.Pictures.alt(%{description: nil, name: "winter-sale_2.webp"})
      "winter sale 2"
      iex> MishkaAutomation.Builder.Pictures.alt(%{description: nil, name: "mug-png"})
      "mug"
  """
  @spec alt(map()) :: String.t()
  def alt(%{description: description, name: name}) do
    case String.trim(description || "") do
      "" ->
        (name || "")
        |> String.replace(@ending, "")
        |> String.replace(~r/[-_\s]+/u, " ")
        |> String.trim()

      said ->
        said
    end
  end

  ## Finding

  @doc """
  The pictures of the site whose name, description or folder holds one of `words`, best first, at most
  #{@told}; the newest ones with no words. `note` says what to do when there is none. One query.
  """
  @spec search(String.t() | nil, ctx()) :: {:ok, map()} | {:error, term()}
  def search(text, ctx) do
    words = Fitting.words(text)

    with {:ok, rows} <- words |> found(ctx) |> Ash.read(page: false) do
      fit = Fitting.best(rows, words, &{&1.name || "", "#{&1.description} #{folder(&1)}"})
      pictures = (fit ++ (rows -- fit)) |> Enum.take(@told) |> Enum.map(&told/1)
      {:ok, %{pictures: pictures, note: note(pictures, words)}}
    end
  end

  defp found(words, ctx) do
    ctx
    |> of_site()
    |> Ash.Query.filter(type == :images)
    |> Ash.Query.filter(^holds(words))
    |> Ash.Query.select([:id, :name, :description, :dimensions, :media_category_id])
    |> Ash.Query.load(media_category: [:name])
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(@read)
  end

  defp holds([]), do: true

  defp holds(words) do
    words
    |> Enum.map(&short/1)
    |> Enum.reduce(Ash.Expr.expr(false), fn word, found ->
      Ash.Expr.expr(
        ^found or contains(string_downcase(name), ^word) or
          contains(string_downcase(description), ^word) or
          contains(string_downcase(media_category.name), ^word)
      )
    end)
  end

  # "mugs" finds "mug".
  defp short(word) do
    case String.replace_suffix(word, "s", "") do
      short when byte_size(short) > 2 -> short
      _too_short -> word
    end
  end

  # A master reads any site's library, so it names the site; a site user reads its own.
  defp of_site(%{actor: %{site_id: nil} = actor, site_id: site_id}) do
    Media
    |> Ash.Query.for_read(:master_read, %{}, actor: actor)
    |> Ash.Query.filter(site_id == ^site_id)
  end

  defp of_site(%{actor: actor, site_id: site_id}),
    do: Ash.Query.for_read(Media, :read, %{}, actor: actor, tenant: site_id)

  # Words that came with a file are data: a model reads what a person would see of them.
  defp told(media) do
    words =
      for {key, "" <> text} <- [name: media.name, alt: alt(media), folder: folder(media)],
          into: %{},
          do: {key, Clean.text(text)}

    %{picture: mark(media.id)}
    |> Map.merge(words)
    |> Map.merge(size(media.dimensions))
  end

  defp folder(%{media_category: %{name: name}}), do: name
  defp folder(_none), do: nil

  defp size(%{} = dimensions) do
    case {side(dimensions, :width), side(dimensions, :height)} do
      {width, height} when is_integer(width) and is_integer(height) and height > 0 ->
        %{size: "#{width}x#{height}", shape: shape(width / height)}

      _unknown ->
        %{}
    end
  end

  defp size(_none), do: %{}

  defp side(dimensions, side), do: dimensions[side] || dimensions[Atom.to_string(side)]

  defp shape(ratio) when ratio > 1.2, do: "wide"
  defp shape(ratio) when ratio < 0.84, do: "tall"
  defp shape(_ratio), do: "square"

  defp note([], []), do: "The media library has no picture. Place none, and say so."

  defp note([], _words),
    do:
      "No picture has these words. Look once more with other words, or with none for the newest. When none fits, place none and say so."

  defp note(_some, _words),
    do:
      "Write the picture's value, such as media:<id>, as the src of an <img>. Its address, alt and sizes are written for you."

  @doc "The pictures `ids` of the site, by id, as the person may read them; an id that is none is left out."
  @spec by_id([String.t()], ctx()) :: %{String.t() => map()}
  def by_id([], _ctx), do: %{}

  def by_id(ids, ctx) do
    ctx
    |> of_site()
    |> Ash.Query.filter(id in ^ids and type == :images)
    |> Ash.read(page: false)
    |> case do
      {:ok, rows} -> Map.new(rows, &{&1.id, &1})
      {:error, _refused} -> %{}
    end
  end

  @doc "The one picture `text` names, `media:<id>`, as the person may read it, or the sentence that says why not."
  @spec named(String.t(), ctx()) :: {:ok, map()} | {:error, String.t()}
  def named(text, ctx) do
    ids = text |> ids() |> Enum.take(1)

    with :ok <- allowed(ctx),
         {:ok, pictures} <- known(ids, ids == [], ctx) do
      {:ok, pictures[hd(ids)]}
    end
  end

  @doc """
  The pictures `ids` of the site `site_id`, by id, for a question the assistant asked: it was handed them as
  the person who asked, so whoever reads the talk sees them.
  """
  @spec shown([String.t()], String.t()) :: %{String.t() => map()}
  def shown([], _site_id), do: %{}

  def shown(ids, site_id) do
    Media
    |> Ash.Query.for_read(:read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(id in ^ids and type == :images)
    |> Ash.read!(page: false)
    |> Map.new(&{&1.id, &1})
  end

  @doc "The ids of the pictures `text` names, in its order, each once."
  @spec ids(String.t() | nil) :: [String.t()]
  def ids(text) when is_binary(text) do
    @named
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [id] -> String.downcase(id) end)
    |> Enum.uniq()
  end

  def ids(_none), do: []

  @doc """
  `text` with each picture it names said by the words of `said` (id to words), or left out, as is any other
  id that stands alone: a person has no use for one. One in an address stays.

      iex> MishkaAutomation.Builder.Pictures.reworded("Is it media:0199c1e2-0000-7000-8000-000000000001 (the mug)?", %{})
      "Is it (the mug)?"
  """
  @spec reworded(String.t(), %{String.t() => String.t()}) :: String.t()
  def reworded(text, said) do
    @named
    |> Regex.replace(text, fn _whole, id -> said[String.downcase(id)] || "" end)
    |> then(&Regex.replace(@alone, &1, fn id -> said[String.downcase(id)] || "" end))
    |> String.replace(~r/\(\s*\)|`\s*`/u, "")
    |> String.replace(~r/[^\S\n]{2,}/u, " ")
    |> String.replace(~r/[^\S\n]+([.,;:!?؟])/u, "\\1")
  end

  # An item of a list, and where one sentence ends and the next begins.
  @item ~r/\A\s*(?:[-*•]|\d+[.)])\s/u
  @sentence ~r/(?<=[.!?؟？])[^\S\n]+/u

  @doc """
  The words of the question `text` without the list of the pictures it names, which the person sees small
  under it: a line or a sentence that holds nothing else, an item of a list, and a sentence that names
  several. What asks the question stays.

      iex> MishkaAutomation.Builder.Pictures.unlisted("Two fit. Which one?\\n\\n- An oak: media:0199c1e2-0000-7000-8000-000000000001")
      "Two fit. Which one?"
  """
  @spec unlisted(String.t()) :: String.t()
  def unlisted(text) do
    text
    |> String.split("\n")
    |> Enum.flat_map(&unlisted_line/1)
    |> Enum.join("\n")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.trim()
  end

  defp unlisted_line(line) do
    kept = line |> String.split(@sentence) |> Enum.reject(&listed?/1) |> Enum.join(" ")
    if kept == "" and line != "", do: [], else: [kept]
  end

  defp listed?(sentence) do
    named = length(Regex.scan(@named, sentence))

    named > 0 and not String.contains?(sentence, ["?", "؟", "？"]) and
      (named > 1 or sentence =~ @item or not (Regex.replace(@named, sentence, "") =~ ~r/\p{L}/u))
  end

  ## Who may

  @doc """
  Whether `caller` may use the tool named `name` though it holds none of its permissions: `media.find`
  alone, for the assistant that answers in the page editor, when the person may read the library there by
  hand. That it is this assistant is on its `origin` (`:page_editor`), which the Agent step writes and no
  caller can. No query.
  """
  @spec by_hand?(String.t(), Caller.t()) :: boolean()
  def by_hand?(@tool, %Caller{user: %{} = person, origin: %{page_editor: true}, site_id: site_id}),
      do: Scope.may?(Media, :read, person, site_id)

  def by_hand?(_another_tool, _caller), do: false

  @doc "Whether `media.find` is offered to the person the call is for, or the sentence that says why not."
  @spec allowed(ctx()) :: :ok | {:error, String.t()}
  def allowed(%{actor: actor, site_id: site_id} = ctx) do
    with {:ok, caller} <-
           Caller.builder(%{
             user: actor,
             site_id: site_id,
             group: "all",
             read_only: false,
             origin: ctx[:origin]
           }),
         %{@tool => {:ok, _tool, _verdict}} <- Catalog.verdicts(caller, "all", [@tool]) do
      :ok
    else
      _kept_from ->
        {:error,
         said(
           gettext_noop(
             "The pictures of the media library are not open to this person through an assistant here: place none, and say so."
           )
         )}
    end
  end

  ## Filling

  @doc """
  `ops` with each picture of the library they name written out (the moduledoc): `sent`, what the editor
  applies, and `said`, one op for each the agent sent, which
  `MishkaAutomation.Builder.PageChanged` tells in words. `document` of `ctx` answers the document the
  ops are for (`builder:document:read`), asked only when a picture goes onto an element that is there.
  Ops that name none are answered as they are, with no query.
  """
  @spec fill([map()] | term(), ctx()) ::
          {:ok, %{sent: [map()], said: [map()]} | %{sent: term(), said: term()}}
          | {:error, String.t()}
  def fill(ops, ctx) when is_list(ops) do
    written = Enum.flat_map(ops, &written/1)

    case {Enum.any?(written, &(&1 =~ @misnamed)), written |> Enum.join(" ") |> ids()} do
      {false, []} -> {:ok, %{sent: ops, said: ops}}
      {misnamed?, ids} -> filled(ops, ids, misnamed?, ctx)
    end
  end

  def fill(ops, _ctx), do: {:ok, %{sent: ops, said: ops}}

  # What an op writes where an address can be. Words a visitor reads are left alone.
  defp written(%{} = op), do: for(key <- ["template", "value"], "" <> text <- [op[key]], do: text)
  defp written(_no_op), do: []

  defp filled(ops, ids, misnamed?, ctx) do
    with :ok <- allowed(ctx),
         {:ok, pictures} <- known(ids, misnamed?, ctx) do
      ctx = Map.merge(ctx, %{pictures: pictures, declared: declared(ops, ctx)})
      tree = tree(ops, ctx)
      replaced = replaced(ops)

      {sent, {said, later}} =
        ops
        |> Enum.reject(&typed_over?(&1, replaced))
        |> Enum.flat_map_reduce({[], []}, fn op, {said, later} ->
          {op, told, more} = written_out(op, tree, ctx)
          {[op], {[told | said], later ++ more}}
        end)

      # After the agent's own, so a refusal names an op by the place the agent gave it.
      {:ok, %{sent: sent ++ later, said: Enum.reverse(said)}}
    end
  end

  # Each name is an id of a picture here, and none is written in another way, such as a file's name.
  defp known(ids, misnamed?, ctx) do
    pictures = by_id(ids, ctx)

    case {Enum.reject(ids, &is_map_key(pictures, &1)), misnamed?} do
      {[], false} ->
        {:ok, pictures}

      {[id | _more], _misnamed} ->
        {:error,
         said(
           gettext_noop(
             "{$picture} is no picture of this site. Use one media.find answered, as it stands there."
           ),
           picture: mark(id)
         )}

      {[], true} ->
        {:error,
         said(
           gettext_noop(
             "A picture is named by media: and the id media.find answered, never by its file's name."
           )
         )}
    end
  end

  # The attributes the components in the new parts take, read only when one is handed a picture.
  defp declared(ops, ctx) do
    names =
      for %{"kind" => "insert", "template" => "" <> heex} <- ops,
          String.contains?(heex, @mark),
          {:ok, tree} <- [Tree.parse(heex)],
          %{kind: :component} = node <- Tree.walk(tree),
          picture(node),
          "" <> name <- [Node.component_name(node)],
          do: name

    PageComponents.declared(Enum.uniq(names), ctx)
  end

  # The document as it stands, for what an element there holds already.
  defp tree(ops, ctx) do
    with true <- Enum.any?(ops, &src?/1),
         {:ok, %{heex: heex}} <- ctx.document.(),
         {:ok, tree} <- Tree.parse(heex) do
      tree
    else
      _not_needed_or_gone -> nil
    end
  end

  defp src?(%{"kind" => "set_attr", "name" => "src", "value" => "" <> value}),
    do: Regex.match?(@whole, String.trim(value))

  defp src?(_another), do: false

  defp replaced(ops), do: for(op <- ops, src?(op), into: MapSet.new(), do: op["node_id"])

  # What the agent typed of a picture it replaces in the same call.
  defp typed_over?(%{"kind" => kind, "name" => name, "node_id" => id}, replaced)
       when kind in ["set_attr", "delete_attr"] and name in @own,
       do: id in replaced

  defp typed_over?(_op, _replaced), do: false

  defp written_out(%{"kind" => "insert", "template" => "" <> heex} = op, _tree, ctx) do
    with true <- String.contains?(heex, @mark),
         {:ok, tree} <- Tree.parse(heex) do
      nodes = Map.new(tree.nodes, fn {id, node} -> {id, pictured(node, tree, ctx)} end)
      heex = Serializer.serialize(%{tree | nodes: nodes})
      op = %{op | "template" => addressed(heex, ctx)}
      {op, op, []}
    else
      _none_or_unread -> {op, op, []}
    end
  end

  defp written_out(%{"kind" => "set_attr", "value" => "" <> value} = op, tree, ctx) do
    case src?(op) do
      true ->
        media = Map.fetch!(ctx.pictures, value |> ids() |> hd())
        attributes = Derivatives.attributes(media, sizes: sizes_there(op, tree))
        op = %{op | "value" => attributes["src"]}
        {op, Map.put(op, "picture", alt(media)), beside(op, tree, attributes, media)}

      false ->
        op = %{op | "value" => addressed(value, ctx)}
        {op, op, []}
    end
  end

  defp written_out(%{"value" => "" <> value} = op, _tree, ctx) do
    op = %{op | "value" => addressed(value, ctx)}
    {op, op, []}
  end

  defp written_out(op, _tree, _ctx), do: {op, op, []}

  defp sizes_there(%{"node_id" => id}, %{} = tree) do
    case Enum.find(Tree.walk(tree), &(Node.literal(&1, @id) == id)) do
      nil -> PictureSizes.of(nil, nil)
      node -> sizes(node, tree)
    end
  end

  defp sizes_there(_op, _unread), do: PictureSizes.of(nil, nil)

  defp sizes(%{parent_id: parent_id} = node, tree) do
    around = parent_id && Tree.get(tree, parent_id)
    PictureSizes.of(Node.literal(node, "class"), around && Node.literal(around, "class"))
  end

  @doc """
  `ops`, as `fill/2` wrote them, with the `sizes` of each picture of the document `heex` whose width they
  change by its classes or by those of the grid around it, so it still loads the file that fits. Only a
  `sizes` written here is followed: another one is a person's own.
  """
  @spec resized([map()], String.t()) :: [map()]
  def resized(ops, heex) do
    classes =
      for %{"kind" => "set_attr", "name" => "class", "node_id" => id, "value" => "" <> value} <-
            ops,
          into: %{},
          do: {id, value}

    with true <- classes != %{},
         {:ok, tree} <- Tree.parse(heex) do
      held =
        for %{"name" => "sizes", "value" => sizes, "node_id" => id} <- ops,
            into: %{},
            do: {id, sizes}

      ops ++ Enum.flat_map(Tree.walk(tree), &followed(&1, tree, classes, held))
    else
      _no_class_or_unread -> ops
    end
  end

  defp followed(%{kind: :tag, tag: "img", parent_id: parent_id} = node, tree, classes, held) do
    around = parent_id && Tree.get(tree, parent_id)
    id = Node.literal(node, @id)
    sizes = held[id] || Node.literal(node, "sizes")
    now = PictureSizes.of(class(node, classes), around && class(around, classes))

    if sizes not in [nil, now] and sizes == sizes(node, tree),
      do: [set(id, "sizes", now)],
      else: []
  end

  defp followed(_another, _tree, _classes, _held), do: []

  defp class(node, classes), do: classes[Node.literal(node, @id)] || Node.literal(node, "class")

  # The rest of what an `<img>` that is there carries, each only where it is not so already.
  defp beside(%{"node_id" => id}, %{} = tree, attributes, media) do
    case Enum.find(Tree.walk(tree), &(Node.literal(&1, @id) == id)) do
      %{kind: :tag, tag: "img"} = node ->
        says = Map.put(attributes, "alt", alt(media))

        Enum.flat_map(@own, &mended(id, &1, says[&1], Node.attr(node, &1)))

      _no_picture ->
        []
    end
  end

  defp beside(_op, _unread, _attributes, _media), do: []

  defp mended(_id, _name, nil, nil), do: []

  defp mended(id, name, nil, _held),
    do: [%{"kind" => "delete_attr", "node_id" => id, "name" => name}]

  defp mended(id, name, value, held) do
    value = to_string(value)
    if held == {:string, value}, do: [], else: [set(id, name, value)]
  end

  defp set(id, name, value),
    do: %{"kind" => "set_attr", "node_id" => id, "name" => name, "value" => value}

  defp picture(node) do
    with "" <> value <- Node.literal(node, "src"),
         [_whole, id] <- Regex.run(@whole, value) do
      String.downcase(id)
    else
      _no_picture -> nil
    end
  end

  defp pictured(%{attrs: [_one | _more]} = node, tree, ctx) do
    case picture(node) do
      nil -> node
      id -> %{node | attrs: library(node, tree, Map.fetch!(ctx.pictures, id), ctx)}
    end
  end

  defp pictured(node, _tree, _ctx), do: node

  defp library(node, tree, media, ctx) do
    attributes = Derivatives.attributes(media, sizes: sizes(node, tree))
    takes = takes(node, ctx)
    says = Map.put(attributes, "alt", alt(media))
    kept = Enum.reject(node.attrs, fn attr -> is_tuple(attr) and elem(attr, 0) in takes end)

    Enum.map(kept, fn
      {"src", _mark} -> {"src", {:string, attributes["src"]}}
      attr -> attr
    end) ++ for(name <- takes, value = says[name], do: {name, {:string, to_string(value)}})
  end

  defp takes(%{kind: :tag, tag: "img"}, _ctx), do: @own

  defp takes(%{kind: :component} = node, %{declared: declared}),
    do: Enum.filter(@own, &(&1 in Map.get(declared, Node.component_name(node), [])))

  defp takes(_another, _ctx), do: []

  # The stored address, wherever else a picture is named: in a list's item, a style, a link.
  defp addressed(text, ctx) do
    Regex.replace(@named, text, fn _whole, id ->
      ctx.pictures
      |> Map.fetch!(String.downcase(id))
      |> Map.fetch!(:relative_path)
      |> String.replace(~r/[\s"'\\{}<>#]/u, &URI.encode(&1, fn _letter -> false end))
    end)
  end

  ## An address nobody gave

  @doc """
  The first address of a picture in `ops` that is not from the library, nor in `heex`, the document, nor
  in what `given` answers, the words of the person, which is asked only when there is one; or nil.
  """
  @spec unknown([map()] | term(), String.t(), (-> String.t())) :: String.t() | nil
  def unknown(ops, heex, given) when is_list(ops) do
    replaced = replaced(ops)

    ops
    |> Enum.reject(&typed_over?(&1, replaced))
    |> Enum.flat_map(&addresses/1)
    |> Enum.uniq()
    |> Enum.reject(&(String.starts_with?(&1, @mark) or String.contains?(heex, &1)))
    |> case do
      [] -> nil
      left -> said_by(left, given.())
    end
  end

  def unknown(_no_list, _heex, _given), do: nil

  defp said_by(left, words), do: Enum.find(left, &(not String.contains?(words, &1)))

  defp addresses(%{"kind" => "insert", "template" => "" <> heex}) do
    case Tree.parse(heex) do
      {:ok, tree} ->
        for node <- Tree.walk(tree),
            {name, {:string, value}} <- node.attrs,
            # What is dropped beside a picture of the library (`fill/2`).
            name not in @own or is_nil(picture(node)),
            address <- addresses(node.tag, name, value),
            reduce: heex |> in_style() |> Enum.reverse() do
          found -> [address | found]
        end

      _unread ->
        []
    end
  end

  defp addresses(%{"kind" => "set_attr", "name" => "" <> name, "value" => "" <> value}),
    do: addresses(nil, name, value)

  defp addresses(%{"kind" => "set_style", "value" => "" <> value}), do: in_style(value)
  defp addresses(_op), do: []

  defp addresses(_tag, name, value) when name in ["srcset", "imagesrcset"],
    do: for(part <- String.split(value, ","), [address | _w] <- [String.split(part)], do: address)

  defp addresses("img", "src", value), do: List.wrap(filled(value))
  defp addresses(_tag, "poster", value), do: List.wrap(filled(value))

  # A link may lead to a picture's file as to any other.
  defp addresses(_tag, "href", _value), do: []

  defp addresses(_tag, _name, value),
    do: if(Regex.match?(@picture_file, value), do: [String.trim(value)], else: [])

  defp in_style(value),
    do: for([address] <- Regex.scan(@in_style, value, capture: :all_but_first), do: address)

  defp filled(value) do
    case String.trim(value) do
      "" -> nil
      address -> address
    end
  end

  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
