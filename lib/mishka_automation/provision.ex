# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Provision do
  @moduledoc """
  What setting Automation up on a site gives it: the permission names its pages and API are gated
  by, so a site's admin can be granted them. The names are shared by every site, so the first
  site's install creates them and every later one finds them; the system writes them, whoever
  asked, through `MishkaCmsCore.Install.Bootstrap.ensure_permissions/1`, as
  `MishkaCmsCore.Runtime.ExtensionProvision` does for every extension. Automation ships no
  components, pages or snippets: every agent key and sign-in of every person is made and managed
  by an admin on the MCP hub's dashboard pages, never on a page of the site (owner, 2026-12-13).
  Each install also makes sure the site has its Site memory
  and the memory of each of its projects (`MishkaAutomation.Knowledge.ensure_memories/1`).

  The module is the extension's plugin on `installer:extension:install`
  (`MishkaCmsCore.Install.Extensions`): subscribing is what makes the extension installable, and
  `:extra` is what the installer's picker shows. It answers the payload whose `key` is
  `"mishka_automation"` with `install/2`'s report, appended to `reports`, and hands every other
  payload on untouched. Installing needs `admin:dashboard:runtime:site`; a site's admin installs it
  only on their own site. With no actor it runs only while the CMS itself is being installed.

  ## The names

    * `admin:dashboard:automation:*` and `admin:api:automation:*`: all of Automation.
    * `…:workflow`: workflows and their versions.
    * `…:project`: projects and who is a member of them.
    * `…:run`, `…:decision`, `…:template`, `…:library`, `…:settings`: the Runs, Decisions,
      Templates, step type and Settings pages (the workflow area opens all but Settings too).
    * `…:script`: writing or changing a Lua script in a workflow (a Run a Lua script step, a
      group done by a Lua expression), on top of `…:workflow`
      (`MishkaAutomation.Resources.Validations.ScriptWriter`).
    * `…:knowledge`: reading Knowledge's memories and notes, each as its memory and scope allow
      (`MishkaAutomation.Resources.Checks.KnowledgeReach`); `…:knowledge:write` adds, edits and
      archives notes, `…:knowledge:memory` manages the memories, `…:knowledge:share` approves a
      note that waits for a person.
    * `…:evals`: the Evals page with the eval suites of the parts one may read, a workflow's by
      its project role (`MishkaAutomation.Resources.Checks.EvalReach`). `…:evals:write` changes the suites of the
      parts one may read, their examples, and runs and stops them.
    * `…:checks`: Checks and learning, the page of what a run's work is checked by and what the
      site learned from its reviewers (#41). A lesson on it is read and approved with Knowledge's
      own permissions.
    * `…:<permission>` of every other script language (`MishkaAutomation.ScriptLanguage`), such
      as `…:script_elixir`: writing code in that language, on top of `…:workflow`.

  What a person may do with one workflow is then their role in its project
  (`MishkaAutomation.Checks.ProjectRole`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  use MishkaInstaller.Event.Hook,
    event: "installer:extension:install",
    initial: %{
      priority: 60,
      extra: [
        %{
          label: gettext_noop("Automation"),
          summary: gettext_noop("Workflows, runs and the decisions people make on them"),
          fields: []
        }
      ]
    }

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Install
  alias MishkaCmsCore.Runtime.ExtensionProvision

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
    {"admin:dashboard:automation:knowledge",
     "Reading the memories and notes one may read, on the dashboard."},
    {"admin:dashboard:automation:knowledge:write",
     "Adding, editing and archiving notes in the memories one may write to, on the dashboard."},
    {"admin:dashboard:automation:knowledge:memory",
     "Making, changing and deleting memories, and who reads and writes each, on the dashboard."},
    {"admin:dashboard:automation:knowledge:share",
     "Approving a note that waits for a person, or sharing one wider, on the dashboard."},
    {"admin:dashboard:automation:evals",
     "The Evals page with the eval suites of the parts one may read, on the dashboard."},
    {"admin:dashboard:automation:evals:write",
     "Changing, running and stopping the eval suites of the parts one may read, on the dashboard."},
    {"admin:dashboard:automation:checks",
     "Checks and learning on the dashboard: the checks a run passes and the site's lessons."},
    {"admin:dashboard:automation:bots",
     "The bots and the teams of a site, and what they do, on the dashboard."},
    {"admin:dashboard:automation:bots:write",
     "Making, changing, holding and talking to bots and teams, on the dashboard."},
    {"admin:dashboard:automation:channels",
     "The chat platforms of a site, their rooms and their log, on the dashboard."},
    {"admin:dashboard:automation:channels:write",
     "Connecting, changing and pausing a site's account on a chat platform, on the dashboard."},
    {"admin:dashboard:automation:agents",
     "The coding agents of a site, their machines and their tasks, on the dashboard."},
    {"admin:dashboard:automation:agents:write",
     "Pairing and changing machines, and giving coding agents their tasks, on the dashboard."},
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
     "Every MCP client of the site over the admin API: read, change, rotate, revoke, and keys that act as another person."},
    {"admin:api:automation:knowledge",
     "Reading the memories and notes one may read, over the admin API."},
    {"admin:api:automation:knowledge:write",
     "Adding, editing and archiving notes in the memories one may write to, over the admin API."},
    {"admin:api:automation:knowledge:memory",
     "Making, changing and deleting memories, and who reads and writes each, over the admin API."},
    {"admin:api:automation:knowledge:share",
     "Approving a note that waits for a person, or sharing one wider, over the admin API."},
    {"admin:api:automation:evals",
     "The eval suites of the parts one may read and how their runs went, over the admin API."},
    {"admin:api:automation:evals:write",
     "Changing, running and stopping the eval suites of the parts one may read, over the admin API."},
    {"admin:api:automation:checks",
     "The checks a run passes and what a site learned, over the admin API."},
    {"admin:api:automation:bots",
     "The bots and the teams of a site, and what they do, over the admin API."},
    {"admin:api:automation:bots:write",
     "Making, changing, holding and talking to bots and teams, over the admin API."},
    {"admin:api:automation:channels",
     "The chat platforms of a site, their rooms and their log, over the admin API."},
    {"admin:api:automation:channels:write",
     "Connecting, changing and pausing a site's account on a chat platform, over the admin API."},
    {"admin:api:automation:agents",
     "The coding agents of a site, their machines and their tasks, over the admin API."},
    {"admin:api:automation:agents:write",
     "Pairing and changing machines, and giving coding agents their tasks, over the admin API."}
  ]

  @required ["admin:dashboard:runtime:site"]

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
  What Automation declares about itself, the part of `MishkaCmsCore.Runtime.ExtensionProvision`'s
  manifest it has: its app, its section and the permission names it ships. It has no bundle, pages
  or snippet, so `install/2` creates the names itself; the manifest is how the host and the core
  read which names an extension ships.
  """
  @spec manifest() :: %{
          app: atom(),
          section: String.t(),
          permissions: [{String.t(), String.t()}]
        }
  def manifest, do: %{app: :mishka_automation, section: @key, permissions: permissions()}

  @doc """
  Whether `actor` may set Automation up on their site: they hold `admin:dashboard:runtime:site`.
  The Overview's "Not set up" badge and installer ask it (`MishkaAutomationWeb.Overview.Setup`).
  """
  @spec allowed?(map() | nil) :: boolean()
  def allowed?(nil), do: false
  def allowed?(actor), do: not_held(actor) == []

  @doc """
  Installs Automation on `site_id` as `actor` and answers the report the installer shows, in the
  shape of `t:MishkaCmsCore.Runtime.ExtensionProvision.report/0` (`permissions` names the ones
  created by this install), or `%{error: message}` when `actor` may not. A second run creates
  nothing more.
  """
  @spec install(String.t(), map() | nil) :: ExtensionProvision.report() | %{error: String.t()}
  def install(site_id, actor), do: installed({site_id, refused(site_id, actor)})

  defp installed({site_id, nil}) do
    created = ExtensionProvision.ensure_permissions(manifest())
    MishkaAutomation.Knowledge.ensure_memories(site_id)
    report(created)
  end

  defp installed({_site_id, message}), do: %{error: message}

  defp refused(_site_id, nil), do: wizard_refusal(Install.installed?())

  defp refused(site_id, %{site_id: own}) when is_binary(own) and own != site_id,
    do: gettext("A site's admin sets Automation up on their own site only.")

  defp refused(_site_id, actor), do: actor |> not_held() |> missing()

  defp not_held(actor) do
    actor = AccessPermissions.with_permissions(actor)
    Enum.reject(@required, &AccessPermissions.match?(actor, %{}, permissions: [&1]))
  end

  defp missing([]), do: nil
  defp missing(names), do: missing_message(names)

  defp wizard_refusal(true), do: missing_message(@required)
  defp wizard_refusal(false), do: nil

  defp missing_message(names),
    do:
      gettext("Setting Automation up needs these permissions: {$names}",
        names: Enum.join(names, ", ")
      )

  defp report(created) do
    %{
      version: :mishka_automation |> Application.spec(:vsn) |> to_string(),
      permissions: created,
      components: [],
      pages: [],
      snippets: [],
      renamed_pages: [],
      skipped_pages: []
    }
  end
end
