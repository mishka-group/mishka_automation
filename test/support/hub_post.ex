# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubPost do
  @moduledoc """
  A test post an agent writes through the hub, declared as an extension declares its resources
  (Ash constraints, guarded_struct fields, a slug change, validations and database checks), to
  read what `describe_tool` says of them (`MishkaAutomation.Hub.Limits`,
  `MishkaAutomation.Hub.Hints`). Only read from the compiled resource: it has no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubPost.Post
    resource MishkaAutomation.Test.HubPost.Drifted
  end
end

defmodule MishkaAutomation.Test.HubPost.Post do
  @moduledoc "The test post: see `MishkaAutomation.Test.HubPost`."
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubPost,
    data_layer: AshPostgres.DataLayer,
    extensions: [GuardedStruct.AshResource]

  postgres do
    table "hub_test_posts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    check_constraints do
      check_constraint :status, "published_needs_time",
        check: "status != 'published' OR published_at IS NOT NULL",
        message: "A published post needs published_at."

      check_constraint :title, "title_length",
        check: "length(title) <= 200",
        message: "Title is at most 200 letters."
    end
  end

  guardedstruct do
    auto_wire true

    field :title, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=200)"

    field :body, :string, derives: "sanitize(basic_html) validate(optional=[string])"

    field :tags, {:array, :string},
      derives: "sanitize(reject_empty, uniq) validate(list, max_len=10)"

    field :code, :string, derives: "validate(optional=[string, regex=^[a-z]+$])"
    field :published_at, :utc_datetime_usec, derives: "validate(optional=[past_datetime])"
  end

  actions do
    defaults [:read]

    create :create do
      accept [:title, :slug, :body, :tags, :code, :status, :published_at, :starts_at]

      argument :mode, :string do
        default "quick"
        constraints match: ~r/^(quick|full)$/
      end

      validate compare(:starts_at, greater_than: &DateTime.utc_now/0),
        message: "The start must be ahead."

      validate string_length(:code, max: 8), message: "Code is at most 8 letters."

      change {MishkaSlug.Change, from: :title, into: :slug}
    end

    update :update do
      accept [:title, :status]
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]
    attribute :slug, :string, allow_nil?: false, public?: true, constraints: [max_length: 80]
    attribute :body, :string, public?: true
    attribute :tags, {:array, :string}, default: [], public?: true
    attribute :code, :string, public?: true

    attribute :status, :atom,
      default: :draft,
      public?: true,
      constraints: [one_of: [:draft, :published]]

    attribute :published_at, :utc_datetime_usec, public?: true
    attribute :starts_at, :utc_datetime_usec, public?: true
  end
end

defmodule MishkaAutomation.Test.HubPost.Drifted do
  @moduledoc """
  A resource whose guarded_struct fields and Ash attributes say different things, each way
  `MishkaAutomation.Hub.Limits.drift/1` finds.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubPost,
    data_layer: Ash.DataLayer.Ets,
    extensions: [GuardedStruct.AshResource]

  guardedstruct do
    field :language, :string, derives: "validate(optional=[string, max_len=20])"
    field :kind, :atom, derives: "validate(atom, enum=Atom[draft::published::archived])"
    field :count, :integer, derives: "validate(integer, min_len=1, max_len=9)"
    field :note, :string, enforce: true, derives: "validate(string)"
    field :title, :string, derives: "validate(string, max_len=100)"
  end

  actions do
    defaults [:read]
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :language, :string, public?: true, constraints: [max_length: 10]
    attribute :kind, :atom, public?: true, constraints: [one_of: [:draft, :published]]
    attribute :count, :integer, public?: true, constraints: [min: 0, max: 9]
    attribute :note, :string, public?: true
    attribute :title, :string, public?: true, constraints: [max_length: 100]
  end
end
