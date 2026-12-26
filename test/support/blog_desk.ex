# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.BlogDesk do
  @moduledoc """
  A stand-in of the blog extension for the templates that use it (#269, #34), since Automation
  does not depend on Mishka Blog: `install!/0` loads an OTP application
  named `mishka_blog` for the test and declares the blog's tool `blog:blog_post:create` on a
  resource that takes what the blog's `:create` takes (title, slug, content, language and status,
  the same limits, one slug a site) and asks the same permission, beside `blog:blog_post:destroy`,
  its undo, so it is a change that runs without asking, as the blog's is, unless it publishes or
  schedules the post: that asks a person first, by the blog's own rule. Its update and its read
  `blog:blog_post:read` are declared too. Its posts are kept in
  ETS, so the suite needs no table.

  A create or a change that publishes a post asks `"blog:post:before_publish"` first, as the blog does
  (`MishkaAutomation.Test.BlogDesk.AskBeforePublish`).

  Its other actions are declared as the blog declares them, on `agent:actions`
  (`MishkaAutomation.Test.BlogDesk.Actions`): the published posts, a change of a post, and the
  `approve` and `mark_spam` of a comment, which ask first. `post!/2` and `comment!/2` make a row.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.BlogDesk.BlogPost
  end

  @app {:application, :mishka_blog,
        [description: ~c"the blog, in a test", vsn: ~c"0.0.0", modules: [], applications: []]}

  @doc "Installs the stand-in for the calling test, which is `async: false`."
  @spec install!() :: :ok
  def install! do
    :ok = :application.load(@app)
    ExUnit.Callbacks.on_exit(fn -> Application.unload(:mishka_blog) end)

    MishkaCmsCore.Test.Installer.register!(__MODULE__.Actions, "agent:actions")
    fires!(__MODULE__.Events)

    MishkaCmsCore.Test.Installer.register!(
      __MODULE__.Operations,
      MishkaCmsCore.Agent.Operation.event()
    )
  end

  @doc "Finds the events the plugin `module` of the installer's discovery names, for the test."
  @spec fires!(module()) :: :ok
  def fires!(module) do
    ExUnit.Callbacks.on_exit(&MishkaInstaller.Event.Discovery.refresh/0)
    MishkaCmsCore.Test.Installer.register!(module, "mishka_installer:event:discovery")
    MishkaInstaller.Event.Discovery.refresh()
    :ok
  end

  @doc "A row of `site_id` with `fields`, its times among them, as if it was made then."
  @spec post!(String.t(), map()) :: struct()
  def post!(site_id, fields) do
    title = Map.get(fields, :title, "A post")

    Ash.Seed.seed!(
      MishkaAutomation.Test.BlogDesk.BlogPost,
      Map.merge(
        %{
          title: title,
          slug: title |> String.downcase() |> String.replace(" ", "-"),
          content: "<p>Its text.</p>",
          status: :published,
          published_at: DateTime.utc_now(),
          site_id: site_id
        },
        fields
      ),
      tenant: site_id
    )
  end

  @doc "A comment of `site_id` that waits, with `content`."
  @spec comment!(String.t(), String.t()) :: struct()
  def comment!(site_id, content) do
    Ash.Seed.seed!(
      MishkaBlog.Comment,
      %{content: content, guest_name: "Ana", site_id: site_id},
      tenant: site_id
    )
  end

  @doc "The comment as it is now."
  @spec comment(struct()) :: struct()
  def comment(%{id: id, site_id: site_id}),
    do: Ash.get!(MishkaBlog.Comment, id, tenant: site_id, authorize?: false)

  @doc "The posts of `site_id`, whoever may read them."
  @spec posts(String.t()) :: [struct()]
  def posts(site_id),
    do: Ash.read!(MishkaAutomation.Test.BlogDesk.BlogPost, tenant: site_id, authorize?: false)
end

defmodule MishkaAutomation.Test.BlogDesk.AskBeforePublish do
  @moduledoc """
  Asks `"blog:post:before_publish"` with the changeset before a write that publishes a post, as the
  blog's own change does.
  """
  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    case {changeset.data.status, Changeset.get_attribute(changeset, :status)} do
      {:published, _status} -> changeset
      {_kept, :published} -> Changeset.before_action(changeset, &ask(&1, context.actor))
      _draft -> changeset
    end
  end

  defp ask(changeset, actor) do
    MishkaInstaller.Event.Hook.call("blog:post:before_publish", changeset,
      meta: %{actor: actor, site_id: changeset.tenant, origin: nil}
    )
  end
end

defmodule MishkaAutomation.Test.BlogDesk.BlogPost do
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

    read :published do
      filter expr(status == :published)
      pagination offset?: true, default_limit: 20, max_page_size: 100, countable: true
    end

    update :update do
      primary? true
      require_atomic? false
      accept [:title, :content, :excerpt, :status]
      change MishkaAutomation.Test.BlogDesk.AskBeforePublish
    end

    create :create do
      primary? true
      accept [:title, :slug, :content, :status, :language, :excerpt]
      validate {TenantContext, require_master: false}
      change relate_actor(:made_by, allow_nil?: true)
      change {MishkaSlug.Change, Languages.public_slug(language: :language)}
      change MishkaAutomation.Test.BlogDesk.AskBeforePublish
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

    attribute :published_at, :utc_datetime, public?: true
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    create_timestamp :inserted_at
    update_timestamp :updated_at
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

defmodule MishkaBlog do
  @moduledoc "The stand-in blog's domain of comments, see `MishkaAutomation.Test.BlogDesk`."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaBlog.Comment
  end
end

defmodule MishkaBlog.Comment do
  @moduledoc """
  A comment of the stand-in blog, see `MishkaAutomation.Test.BlogDesk`. It has the blog's own name,
  since the core's notifier names a resource's events after it.
  """
  use Ash.Resource,
    domain: MishkaBlog,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  actions do
    defaults [:read]

    create :create do
      accept [:content, :guest_name]
    end

    update :approve do
      change set_attribute(:status, :approved)
    end

    update :mark_spam do
      change set_attribute(:status, :spam)
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: ["admin:dashboard:blog:post"]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :content, :string, allow_nil?: false, public?: true
    attribute :guest_name, :string, public?: true

    attribute :status, :atom,
      default: :pending,
      public?: true,
      constraints: [one_of: [:pending, :approved, :flagged, :spam]]

    attribute :site_id, :uuid, allow_nil?: false, public?: true
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end
end

defmodule MishkaAutomation.Test.BlogDesk.Events do
  @moduledoc "The events the blog fires that a template starts on."
  use MishkaInstaller.Event.Hook, event: "mishka_installer:event:discovery"

  @impl true
  def call(entries) do
    {:reply,
     entries ++
       [
         %{event: "blog:post:published", app: :mishka_blog},
         %{event: "blog:post:before_publish", app: :mishka_blog},
         %{
           event: "blog:blog_post:after_publish",
           app: :mishka_blog,
           module: MishkaAutomation.Test.BlogDesk.BlogPost
         },
         %{
           event: "blog:blog_post:after_save",
           app: :mishka_blog,
           module: MishkaAutomation.Test.BlogDesk.BlogPost
         },
         %{event: "blog:comment:after_create", app: :mishka_blog, module: MishkaBlog.Comment}
       ]}
  end
end

defmodule MishkaAutomation.Test.BlogDesk.Actions do
  @moduledoc "The stand-in blog's actions, with the rules the blog gives them."
  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaAutomation.Test.BlogDesk, MishkaBlog],
    prefix: "blog",
    group: "content",
    rules: [
      {MishkaAutomation.Test.BlogDesk.BlogPost, :create,
       {:ask, when: [status: ["published", "scheduled"]]}},
      {MishkaAutomation.Test.BlogDesk.BlogPost, :update,
       {:ask, when: [status: ["published", "scheduled"]]}},
      {MishkaBlog.Comment, :approve, :ask},
      {MishkaBlog.Comment, :mark_spam, :ask}
    ]
end

defmodule MishkaAutomation.Test.BlogDesk.Operations do
  @moduledoc "The stand-in blog's operations on the core's `agent:operations` event."
  use MishkaCmsCore.Agent.Operation

  alias MishkaCmsCore.Agent.Operation

  @impl MishkaCmsCore.Agent.Operation
  def operations do
    for {action, about} <- [
          create: "Creates a blog post, a draft unless status says otherwise.",
          update: "Changes a blog post.",
          destroy: "Archives a blog post.",
          read: "Reads the site's blog posts."
        ] do
      Operation.new!(%{
        name: "blog:blog_post:#{action}",
        description: about,
        resource: MishkaAutomation.Test.BlogDesk.BlogPost,
        action: action,
        visibility: ["admin:dashboard:blog:post", "admin:api:blog:post"],
        stages: [:dispatched, :action_committed],
        required: [:action_committed]
      })
    end
  end
end
