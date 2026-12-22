# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.BlogDesk do
  @moduledoc """
  A stand-in of the blog extension for the template "A URL to a draft blog post, with approval"
  (#269), since Automation does not depend on Mishka Blog: `install!/0` loads an OTP application
  named `mishka_blog` for the test and declares the blog's tool `blog:blog_post:create` on a
  resource that takes what the blog's `:create` takes (title, slug, content, language and status,
  the same limits, one slug a site) and asks the same permission, beside `blog:blog_post:destroy`,
  its undo, so it is a change that runs without asking, as the blog's is. Its posts are kept in
  ETS, so the suite needs no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.BlogDesk.Post
  end

  @app {:application, :mishka_blog,
        [description: ~c"the blog, in a test", vsn: ~c"0.0.0", modules: [], applications: []]}

  @doc "Installs the stand-in for the calling test, which is `async: false`."
  @spec install!() :: :ok
  def install! do
    :ok = :application.load(@app)
    ExUnit.Callbacks.on_exit(fn -> Application.unload(:mishka_blog) end)

    MishkaCmsCore.Test.Installer.register!(
      __MODULE__.Operations,
      MishkaCmsCore.Agent.Operation.event()
    )
  end

  @doc "The posts of `site_id`, whoever may read them."
  @spec posts(String.t()) :: [struct()]
  def posts(site_id),
    do: Ash.read!(MishkaAutomation.Test.BlogDesk.Post, tenant: site_id, authorize?: false)
end

defmodule MishkaAutomation.Test.BlogDesk.Post do
  @moduledoc "A post of the stand-in blog, see `MishkaAutomation.Test.BlogDesk`."
  use Ash.Resource,
    domain: MishkaAutomation.Test.BlogDesk,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Languages
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:title, :slug, :content, :status, :language, :excerpt]
      validate {TenantContext, require_master: false}
      change relate_actor(:made_by, allow_nil?: true)
      change {MishkaSlug.Change, Languages.public_slug(language: :language)}
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions,
                    permissions: ["admin:dashboard:blog:post", "admin:api:blog:post"]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 500]
    attribute :slug, :string, allow_nil?: false, public?: true, constraints: [max_length: 255]
    attribute :content, :string, allow_nil?: false, public?: true
    attribute :excerpt, :string, public?: true, constraints: [max_length: 1000]

    attribute :language, :string,
      allow_nil?: false,
      default: "en",
      public?: true,
      constraints: [max_length: 10]

    attribute :status, :atom,
      allow_nil?: false,
      default: :draft,
      public?: true,
      constraints: [one_of: [:draft, :published, :scheduled]]

    attribute :site_id, :uuid, allow_nil?: false, public?: true
  end

  relationships do
    belongs_to :made_by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
    end
  end

  identities do
    identity :slug_of_a_site, [:slug], pre_check_with: MishkaAutomation.Test.BlogDesk
  end
end

defmodule MishkaAutomation.Test.BlogDesk.Operations do
  @moduledoc "The stand-in blog's operations on the core's `agent:operations` event."
  use MishkaCmsCore.Agent.Operation

  alias MishkaCmsCore.Agent.Operation

  @impl MishkaCmsCore.Agent.Operation
  def operations do
    for action <- [:create, :destroy] do
      Operation.new!(%{
        name: "blog:blog_post:#{action}",
        resource: MishkaAutomation.Test.BlogDesk.Post,
        action: action,
        visibility: ["admin:dashboard:blog:post", "admin:api:blog:post"],
        stages: [:dispatched, :action_committed],
        required: [:action_committed]
      })
    end
  end
end
