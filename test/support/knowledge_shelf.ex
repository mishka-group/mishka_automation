# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeShelf do
  @moduledoc """
  A test extension whose published pages Knowledge links (#239), declared as Blog and Document
  declare theirs: one resource kept in ETS with the core's notifier, so a write fires its
  `"automation:shelf_page:after_save"` and `after_destroy` events. `:published` reads the published
  pages a reader may open: one with no owner opens for anyone, an owned one only for its owner. It
  must be paged, two at a time, as Blog's `:public_list` must, so the sweep and the reader's read
  are proven on a read that refuses `page: false`.
  `sources/1` answers the linked sources as plain maps on `"knowledge:sources"`: `"test.shelf"`
  with honest reach tags, and `"test.shelf_loose"` whose tags call every page public, wrong on
  purpose, so only the read as the reader keeps an owned page from someone else; and
  `"test.shelf_locks"`, whose tags are a CMS lock read from a calculation (`{:locks, :lock}`); and
  `"test.shelf_words"`, whose text is a calculation (`:words`), as a core page's is drawn from
  its template.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.KnowledgeShelf.ShelfPage
    resource MishkaAutomation.Test.KnowledgeShelf.ShelfEntry
  end

  @doc "The reach tags of a page: public, or its owner's."
  @spec reach(map()) :: [String.t()]
  def reach(%{owner_id: nil}), do: ["public"]
  def reach(%{owner_id: owner_id}), do: ["user:#{owner_id}"]

  @doc "Where a person opens a page."
  @spec url(map(), String.t()) :: String.t()
  def url(page, _site_id), do: "/shelf/" <> page.slug

  @doc "Where a person opens an entry."
  @spec entry_url(map(), String.t()) :: String.t()
  def entry_url(entry, _site_id), do: "/shelf/entries/" <> entry.id

  @doc "The linked sources of the shelf, as a package that must not depend on Automation hands them."
  @spec sources([map()]) :: [map()]
  def sources(maps) do
    honest = %{
      key: "test.shelf",
      label: "Shelf pages",
      summary: "Published pages, read only",
      mode: :linked,
      resource: MishkaAutomation.Test.KnowledgeShelf.ShelfPage,
      read: :published,
      title: :title,
      text: [:lead, :body],
      format: :html,
      url: {__MODULE__, :url, []},
      reach: {__MODULE__, :reach, []}
    }

    maps ++
      [
        honest,
        %{honest | key: "test.shelf_loose", label: "Loose shelf", reach: ["public"]},
        %{honest | key: "test.shelf_locks", label: "Locked shelf", reach: {:locks, :lock}},
        %{honest | key: "test.shelf_words", label: "Worded shelf", text: [:words]}
      ]
  end

  defmodule Sources do
    @moduledoc "The shelf's hook on `\"knowledge:sources\"`, plugged in by a test."
    def call(%{maps: maps} = data),
      do: {:reply, %{data | maps: MishkaAutomation.Test.KnowledgeShelf.sources(maps)}}
  end

  @doc """
  The sources of the sweep's test (#245): `"test.shelf_entries"`, the shelf's entries, read by
  what changed since the last sweep and in full once a day, their reach their CMS lock; and
  `"test.shelf_unstamped"`, the shelf's pages with no `updated`, read in full by every sweep.
  """
  @spec entry_sources([map()]) :: [map()]
  def entry_sources(maps) do
    entries = %{
      key: "test.shelf_entries",
      label: "Shelf entries",
      summary: "Many entries, read by what changed",
      mode: :linked,
      resource: MishkaAutomation.Test.KnowledgeShelf.ShelfEntry,
      read: :published,
      title: :title,
      text: [:body],
      format: :text,
      url: {__MODULE__, :entry_url, []},
      reach: {:locks, :permissions},
      updated: :updated_at,
      full_sweep_hours: 24
    }

    unstamped =
      maps
      |> sources()
      |> Enum.find(&(&1.key == "test.shelf"))
      |> Map.merge(%{key: "test.shelf_unstamped", label: "Unstamped shelf", updated: nil})

    maps ++ [entries, unstamped]
  end

  defmodule EntrySources do
    @moduledoc "The hook of the sweep's test sources on `\"knowledge:sources\"`, plugged in by a test."
    def call(%{maps: maps} = data),
      do: {:reply, %{data | maps: MishkaAutomation.Test.KnowledgeShelf.entry_sources(maps)}}
  end
end

defmodule MishkaAutomation.Test.KnowledgeShelf.ShelfPage do
  @moduledoc "A page of the test shelf: see `MishkaAutomation.Test.KnowledgeShelf`."
  use Ash.Resource,
    domain: MishkaAutomation.Test.KnowledgeShelf,
    otp_app: :mishka_automation,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  actions do
    defaults [:read, :destroy]

    read :published do
      filter expr(published == true)
      pagination offset?: true, default_limit: 2, max_page_size: 2, countable: true
    end

    create :write do
      accept [:site_id, :owner_id, :title, :slug, :lead, :body, :published, :permissions]
    end

    update :edit do
      accept [:title, :lead, :body, :published, :owner_id]
    end
  end

  policies do
    policy action([:write, :edit, :destroy, :read]) do
      authorize_if always()
    end

    policy action(:published) do
      authorize_if expr(is_nil(owner_id))
      authorize_if expr(owner_id == ^actor(:id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :owner_id, :uuid, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :slug, :string, allow_nil?: false, public?: true
    attribute :lead, :string, public?: true
    attribute :body, :string, public?: true
    attribute :published, :boolean, default: true, public?: true
    attribute :permissions, {:array, :string}, default: [], public?: true
    update_timestamp :updated_at, public?: true
  end

  calculations do
    calculate :lock, {:array, :string}, expr(permissions), public?: true
    calculate :words, :string, expr(lead <> " " <> body), public?: true
  end
end

defmodule MishkaAutomation.Test.KnowledgeShelf.ShelfEntry do
  @moduledoc """
  An entry of the test shelf, many of them at once (#245): kept in ETS with the core's notifier,
  its `:published` read answers the published entries, and as a reader only those whose lock
  (`permissions`) opens for them, the way the CMS opens a locked page
  (`MishkaCmsCore.Accounts.Checks.AccessPermissions.match?/3`). `:write` takes `updated_at`, so a
  test makes entries that changed an hour ago; `:relock` changes the lock and keeps `updated_at`,
  as a lock a record inherits changes with no write of its own.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.KnowledgeShelf,
    otp_app: :mishka_automation,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  actions do
    defaults [:read, :destroy]

    read :published do
      filter expr(published == true)

      prepare fn query, context ->
        query
        |> Ash.Query.ensure_selected([:permissions])
        |> Ash.Query.after_action(fn _query, entries ->
          {:ok, Enum.filter(entries, &opens?(&1, context))}
        end)
      end
    end

    create :write do
      accept [:site_id, :title, :body, :published, :permissions, :updated_at]
    end

    update :edit do
      accept [:title, :body, :published, :permissions]
    end

    update :relock do
      accept [:permissions]
      change atomic_update(:updated_at, expr(updated_at))
    end
  end

  policies do
    policy always() do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :body, :string, public?: true
    attribute :published, :boolean, default: true, public?: true
    attribute :permissions, {:array, :string}, default: [], public?: true
    update_timestamp :updated_at, public?: true, writable?: true
  end

  defp opens?(_entry, %{authorize?: false}), do: true
  defp opens?(%{permissions: required}, _context) when required in [nil, []], do: true

  defp opens?(%{permissions: required}, context),
    do: AccessPermissions.match?(Map.get(context, :actor), %{}, permissions: required)
end
