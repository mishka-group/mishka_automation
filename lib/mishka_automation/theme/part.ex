# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Part do
  @moduledoc """
  One kind of row a site's theme is made of (`MishkaAutomation.Theme`, #215): its resource, what
  names a row on every site, and the fields that travel. The CMS's own are the stylesheets, JS
  hooks, components, layouts, error pages, head code, redirects, translations and pages. An
  extension adds its own on `"automation:theme_parts"` (`MishkaAutomation.Plugins`, the
  `:theme_parts` kind), with one hook and one module:

      defmodule MyShop.Theme.Badges do
        use MishkaAutomation.Theme.Part,
          key: "my_shop.badges",
          label: "Badges",
          summary: "The labels on a product's picture.",
          order: 45,
          resource: MyShop.Badge,
          identity: [:name],
          fields: [:name, :text, :colour, :page_id],
          links: [%{field: :page_id, as: "page", part: "pages"}]
      end

  The export, the comparison, the write and the undo read the row through its resource's own
  actions, as the person who asks: `:read`, `:create`, `:update` and `:destroy` on the site's
  tenant, so the resource's policies, validations and hooks decide each row as they do in its
  admin. Only a field named here travels. Name no id, no person, no secret and no counter: a value
  that looks like a secret or holds an id of the site is left out and named, never sent.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :order, integer(),
      default: 50,
      derives: "validate(integer, min_len=0, max_len=100)",
      doc:
        "Its place in a publish, the lowest first: a row is written after the rows it names. Taken in the opposite order by an undo."

    field :resource, module(),
      enforce: true,
      doc: "The Ash resource of its rows, of one site each."

    field :identity, list(atom()),
      enforce: true,
      derives: "validate(list, not_empty)",
      doc: "The fields that name a row on every site: `[:name]`, or a redirect's address."

    field :fields, list(atom()),
      enforce: true,
      derives: "validate(list, not_empty)",
      doc: "Every field that travels, the identity's among them."

    field :links, list(map()),
      default: [],
      derives: "validate(list)",
      doc: """
      The fields that hold another row's id, each `%{field:, as:, part:}`: `part` is the key of the
      part it belongs to, and the bundle says `as` with that row's name in place of the id. A link
      to a row of the same part is written after the rows it names.
      """

    field :unique, list(atom()),
      default: [],
      derives: "validate(list)",
      doc: "The other fields no two rows of a site may share, such as a page's `path`."

    field :single, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a site has at most one, so it is the same row whatever its name is."

    field :actions, atom(),
      default: :site,
      derives: "validate(enum=Atom[site::master])",
      doc: """
      `:site` writes with `:create`, `:update` and `:destroy` on the site's tenant; `:master` with
      `:master_create` (given `site_id`), `:master_update` and `:master_destroy`, for rows only a
      master writes.
      """

    field :undo, atom(),
      default: :fields,
      derives: "validate(enum=Atom[version::fields])",
      doc: """
      How a row that was changed goes back: `:version` restores the version it had
      (`:restore_version_api` with `id` and `version_id`, for a resource whose AshPaperTrail
      versions the core reads), `:fields` updates it with the values it had.
      """

    field :runs, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its rows are code that runs in the browser of every visitor, said on the card."

    callback :refusal, [changeset :: Ash.Changeset.t(), site_id :: String.t()], String.t() | nil,
      doc: """
      Why a row cannot be written, when the resource asks it only as it writes (a hook), so a
      person never approves a theme that then fails: a stylesheet's CSS is built here. The
      changeset is valid. nil when nothing stands against it, and when not given.
      """,
      optional: true

    callback :travels?, [row :: struct()], boolean(),
      doc: "Whether a row belongs in a theme at all; every row when not given.",
      optional: true
  end

  @doc "Whether `row` of the part `module` belongs in a theme (`c:travels?/1`)."
  @spec travels?(module(), struct()) :: boolean()
  def travels?(module, row) do
    case function_exported?(module, :travels?, 1) do
      true -> module.travels?(row)
      false -> true
    end
  end

  @doc "Why the valid `changeset` of the part `module` cannot be written, nil when it can (`c:refusal/2`)."
  @spec refusal(module(), Ash.Changeset.t(), String.t()) :: String.t() | nil
  def refusal(module, changeset, site_id),
    do:
      if(function_exported?(module, :refusal, 2),
        do: module.refusal(changeset, site_id),
        else: nil
      )

  @doc "The installed parts as `info/0` gives them, each with its `module`, in the order of a publish."
  @spec all() :: [map()]
  def all do
    :theme_parts
    |> MishkaAutomation.Plugins.all()
    |> Enum.map(&Map.put(&1.info(), :module, &1))
    |> Enum.sort_by(&{&1.order, &1.key})
  end
end
