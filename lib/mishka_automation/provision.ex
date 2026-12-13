# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Provision do
  @moduledoc """
  What setting Automation up on a site gives it: the permission names its pages and API are gated
  by, so a site's admin can be granted them. The names are shared by every site, so the first
  site's install creates them and every later one finds them; the system writes them, whoever
  asked, through `MishkaCmsCore.Install.Bootstrap.ensure_permissions/1`, as
  `MishkaCmsCore.Runtime.ExtensionProvision` does for every extension; then the one page a site's
  users see, written only where the site has none (`ExtensionProvision.ensure!/4`, never over an
  edit), and the kit's component on it (`priv/cms_ui_kits/mishka_automation.json`):

  | Page | Path | Component |
  |---|---|---|
  | Agent access | `/account/agent-access` | `automation-agent-access`: a signed-in person's own agent keys and sign-ins, their agents' calls and the calls that wait for their yes (`MishkaAutomation.Hub.Account`, #176) |

  The page says `"signed_in_only" => true` and `"automation" => "agent_access"` in its `extra`,
  and `noindex, nofollow` in its robots meta, so the sitemap never lists it; the owner moves it,
  renames it or changes its words in the page builder. Its marker is not `"record"`: a page that
  shows a record opens only for whom a `runtime:page:seo` plugin admits, and no plugin answers for
  this one (`MishkaCmsCore.Runtime.Seo.resolve/2`), so it would be locked to `*`.

  The module is the extension's plugin on `installer:extension:install`
  (`MishkaCmsCore.Install.Extensions`): subscribing is what makes the extension installable, and
  `:extra` is what the installer's picker shows. It answers the payload whose `key` is
  `"mishka_automation"` with `install/2`'s report, appended to `reports`, and hands every other
  payload on untouched. Installing needs what writing a kit and a page needs
  (`MishkaCmsCore.Runtime.ExtensionProvision.required/1`); a site's admin installs it only on their
  own site. With no actor it runs only while the CMS itself is being installed.

  ## The names

    * `admin:dashboard:automation:*` and `admin:api:automation:*`: all of Automation.
    * `…:workflow`: workflows and their versions.
    * `…:project`: projects and who is a member of them.
    * `…:run`, `…:decision`, `…:template`, `…:library`, `…:settings`: the Runs, Decisions,
      Templates, step type and Settings pages (the workflow area opens all but Settings too).
    * `…:script`: writing or changing a Lua script in a workflow (a Run a Lua script step, a
      group done by a Lua expression), on top of `…:workflow`
      (`MishkaAutomation.Resources.Validations.ScriptWriter`).
    * `…:<permission>` of every other script language (`MishkaAutomation.ScriptLanguage`), such
      as `…:script_elixir`: writing code in that language, on top of `…:workflow`.

  What a person may do with one workflow is then their role in its project
  (`MishkaAutomation.Checks.ProjectRole`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @nav [%{label: gettext_noop("Agent access"), to: "/account/agent-access", signed_in_only: true}]

  use MishkaInstaller.Event.Hook,
    event: "installer:extension:install",
    initial: %{
      priority: 60,
      extra: [
        %{
          label: gettext_noop("Automation"),
          summary: gettext_noop("Workflows, runs and the decisions people make on them"),
          fields: [],
          nav: @nav
        }
      ]
    }

  require Ash.Query

  alias MishkaCmsCore.Install
  alias MishkaCmsCore.Install.{Extensions, StarterContent}
  alias MishkaCmsCore.Runtime.{ExtensionProvision, Page, Seo, SiteLayout}

  @permissions [
    {"admin:dashboard:automation:*", "All of Automation on the dashboard."},
    {"admin:dashboard:automation:workflow",
     "Workflows and their versions on the dashboard; what one may do with a workflow is the role in its project."},
    {"admin:dashboard:automation:project", "Projects and their members on the dashboard."},
    {"admin:dashboard:automation:run", "Runs and their records on the dashboard."},
    {"admin:dashboard:automation:decision",
     "The decision cards a run waits on, on the dashboard."},
    {"admin:dashboard:automation:template", "Templates and starting from one, on the dashboard."},
    {"admin:dashboard:automation:library",
     "The step types and what they hold, on the dashboard."},
    {"admin:dashboard:automation:settings", "Automation's settings of a site, on the dashboard."},
    {"admin:dashboard:automation:script",
     "Writing or changing a Lua script in a workflow, on the dashboard, on top of editing it."},
    {"admin:dashboard:automation:hub",
     "The MCP hub's pages on the dashboard: its tool groups and one's own keys."},
    {"admin:dashboard:automation:hub:keys",
     "Making read-only MCP access keys that act as oneself, on the dashboard."},
    {"admin:dashboard:automation:hub:manage",
     "Every MCP client of the site on the dashboard: read, change, rotate, revoke, and keys that act as another person."},
    {"admin:api:automation:*", "All of Automation over the admin API."},
    {"admin:api:automation:workflow", "Workflows and their versions over the admin API."},
    {"admin:api:automation:project", "Projects and their members over the admin API."},
    {"admin:api:automation:run", "Runs and their records over the admin API."},
    {"admin:api:automation:decision", "The decision cards a run waits on, over the admin API."},
    {"admin:api:automation:template", "Templates and starting from one, over the admin API."},
    {"admin:api:automation:library", "The step types and what they hold, over the admin API."},
    {"admin:api:automation:settings", "Automation's settings of a site, over the admin API."},
    {"admin:api:automation:script",
     "Writing or changing a Lua script in a workflow over the admin API, on top of editing it."},
    {"admin:api:automation:hub",
     "The MCP hub's tool groups and one's own keys, over the admin API."},
    {"admin:api:automation:hub:keys",
     "Making read-only MCP access keys that act as oneself, over the admin API."},
    {"admin:api:automation:hub:manage",
     "Every MCP client of the site over the admin API: read, change, rotate, revoke, and keys that act as another person."}
  ]

  @page_path "/account/agent-access"

  @key "mishka_automation"

  @impl true
  def call(%{key: @key, site_id: site_id, ask: :install, reports: reports} = payload)
      when is_binary(site_id) do
    report = install(site_id, Map.get(payload, :actor))
    {:reply, %{payload | reports: reports ++ [report]}}
  end

  def call(payload), do: {:reply, payload}

  @doc """
  The permission names Automation ships, with what each one opens: its own, and the pair of every
  script language other than Lua (`MishkaAutomation.ScriptLanguages.permissions/1`), so a language
  an extension adds is installed with the rest.
  """
  @spec permissions() :: [{String.t(), String.t()}]
  def permissions, do: Enum.uniq_by(@permissions ++ language_permissions(), &elem(&1, 0))

  defp language_permissions do
    for language <- MishkaAutomation.ScriptLanguages.all(),
        label = language.info().label,
        {name, place} <-
          Enum.zip(MishkaAutomation.ScriptLanguages.permissions(language), [
            "on the dashboard",
            "over the admin API"
          ]),
        do:
          {name,
           "Writing or changing #{label} code in a workflow, #{place}, on top of editing it."}
  end

  @doc """
  What Automation declares about itself for `MishkaCmsCore.Runtime.ExtensionProvision`: its app,
  its kit bundle, its section, its one page and the permission names it ships.
  """
  @spec manifest() :: ExtensionProvision.manifest()
  def manifest do
    %{
      app: :mishka_automation,
      bundle_path: bundle_path(),
      section: @key,
      pages: &pages/1,
      permissions: permissions()
    }
  end

  @doc "The kit bundle's absolute path inside Automation's `priv`."
  @spec bundle_path() :: String.t()
  def bundle_path,
    do: Application.app_dir(:mishka_automation, "priv/cms_ui_kits/mishka_automation.json")

  @doc "Where the Agent access page is written unless the site holds that path."
  @spec page_path() :: String.t()
  def page_path, do: @page_path

  @doc """
  The pages Automation ships for `site`, as the Doctor's kit check compares them
  (`MishkaCmsCoreWeb.Live.Admin.Components.KitUpgradePanel`, `:pages`), the same ones `install/2`
  writes.
  """
  @spec sample_pages(map() | String.t(), map() | nil) :: [map()]
  def sample_pages(site, actor \\ nil), do: ExtensionProvision.pages(manifest(), site, actor)

  @doc """
  The links Automation adds to a site's header (its installer `:extra`'s `nav`): the Agent access
  page, for a signed-in visitor only (`MishkaCmsCore.Install.Extensions.nav/1`).
  """
  @spec nav() :: [Extensions.nav_link()]
  def nav, do: Extensions.nav(@nav)

  @doc """
  The path of `site_id`'s Agent access page, found by what it is (`"automation" =>
  "agent_access"`, wherever the owner moved it) or by its first path, or nil when the
  site has none yet. One read, as the system: a page's address is no secret.
  """
  @spec agent_access_path(String.t()) :: String.t() | nil
  def agent_access_path(site_id) when is_binary(site_id) do
    Page
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> Ash.Query.filter(
      site_id == ^site_id and
        (path == ^@page_path or get_path(extra, [:automation]) == "agent_access")
    )
    |> Ash.Query.select([:path])
    |> Ash.Query.limit(1)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %{path: path}} -> path
      _none -> nil
    end
  end

  defp pages(%{id: site_id, name: site_name}) do
    [
      %{
        name: "Agent access",
        title: "Agent access",
        path: @page_path,
        description: nil,
        extra: %{"automation" => "agent_access", "signed_in_only" => true},
        seo_tags: [Seo.stored_tag("meta", %{"name" => "robots"}, "noindex, nofollow")],
        format: :heex,
        template: """
        <div data-role="automation-page" class="pt-10 sm:pt-16">
          <.component
            component_name="automation-agent-access"
            site="#{site_name}"
            id="automation-agent-access"
            current_user={assigns[:current_user]}
          />
        </div>
        """,
        layout_id: SiteLayout.layout_id(site_id),
        active: true
      }
    ]
  end

  @doc """
  Installs Automation on `site_id` as `actor` and answers the report the installer shows, in the
  shape of `t:MishkaCmsCore.Runtime.ExtensionProvision.report/0` (`permissions` names the ones
  created by this install), or `%{error: message}` when `actor` may not.

  Every run, the first and each Repair (the Overview's Doctor) or "Set it up" (the hub page's
  Agent access card), writes only what the site is missing: the kit's component and the page when
  they are gone, never over an edit, and the header's Agent access link when the header has no
  link to that path (`MishkaCmsCore.Install.StarterContent.add_nav_link/2`, never a second one).
  """
  @spec install(String.t(), map() | nil) :: ExtensionProvision.report() | %{error: String.t()}
  def install(site_id, actor), do: site_id |> refusal(actor) |> installed()

  defp installed({nil, site_id, actor}) do
    report = ExtensionProvision.ensure!(manifest(), site_id, %{}, actor: actor)
    Enum.each(nav(), &StarterContent.add_nav_link(site_id, &1))
    report
  end

  defp installed({message, _site_id, _actor}), do: %{error: message}

  defp refusal(site_id, actor), do: {refused(site_id, actor), site_id, actor}

  defp refused(_site_id, nil), do: wizard_refusal(Install.installed?())

  defp refused(site_id, %{site_id: own}) when is_binary(own) and own != site_id,
    do: gettext("A site's admin sets Automation up on their own site only.")

  defp refused(_site_id, actor), do: manifest() |> ExtensionProvision.missing(actor) |> missing()

  defp missing([]), do: nil
  defp missing(names), do: missing_message(names)

  defp wizard_refusal(true), do: missing_message(ExtensionProvision.required(manifest()))
  defp wizard_refusal(false), do: nil

  defp missing_message(names),
    do:
      gettext("Setting Automation up needs these permissions: {$names}",
        names: Enum.join(names, ", ")
      )
end
