# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Routes do
  @moduledoc """
  Mishka Automation's routes, mounted by the CMS through `MishkaCmsCore.ExtensionRouter`: the host
  lists `MishkaAutomationWeb` in `config :mishka_cms_core, extensions: [...]`, and its router's
  `extension_routes(:admin)` puts each `:admin` route under `/admin/dashboard`, behind sign-in.

  Every page here is also an item of `MishkaAutomationWeb.SidebarMenu`, which holds its gate. The
  workflow pages (#56, #29, #57, #30, #34, #63, #31) are all routed here, each a thin LiveView that
  a later change fills in; none adds a route of its own.

  The workflow builder (#33) is mishka_cms_builder's page opened on Automation's editor kind
  (`MishkaAutomationWeb.Builder.WorkflowKind`): an `:admin_standalone` route to the builder's
  `BuilderLive` with the kind's key as its action, so Automation draws no editor page of its own.
  It is routed only when the builder is installed.
  """

  @behaviour MishkaCmsCore.ExtensionRouter

  alias MishkaCmsCoreWeb.Live.Admin.Leave

  @impl true
  @hub MishkaAutomationWeb.Hub.HubController
  @oauth MishkaAutomationWeb.Hub.OAuthController
  @runner MishkaAutomationWeb.Coding.RunnerController
  @consent MishkaAutomationWeb.Hub.ConsentController
  @link MishkaAutomationWeb.Channels.LinkController

  def routes(:admin) do
    [
      {:live, "/automation", MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index, :index},
      {:live, "/automation/control", MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index,
       :index},
      {:live, "/automation/workflows", MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index,
       :index},
      {:live, "/automation/workflows/:id",
       MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Show, :show},
      {:live, "/automation/runs", MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Index, :index},
      {:live, "/automation/runs/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show, :show},
      {:live, "/automation/decisions", MishkaAutomationWeb.Live.Admin.Dashboard.Decisions.Index,
       :index},
      {:live, "/automation/templates", MishkaAutomationWeb.Live.Admin.Dashboard.Templates.Index,
       :index},
      {:live, "/automation/trust", MishkaAutomationWeb.Live.Admin.Dashboard.Trust.Index, :index},
      {:live, "/automation/library", MishkaAutomationWeb.Live.Admin.Dashboard.Library.Index,
       :index},
      {:live, "/automation/library/steps/:key",
       MishkaAutomationWeb.Live.Admin.Dashboard.Library.StepType, :show},
      {:live, "/automation/library/tools/:name",
       MishkaAutomationWeb.Live.Admin.Dashboard.Library.Tool, :show},
      {:live, "/automation/library/skills/:slug",
       MishkaAutomationWeb.Live.Admin.Dashboard.Library.Skill, :show},
      {:live, "/automation/settings", MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index,
       :index},
      {:live, "/automation/settings/connections",
       MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index, :connections},
      {:live, "/automation/settings/connections/:slug",
       MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Connection, :show},
      {:live, "/automation/settings/providers/:id",
       MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Provider, :show},
      {:live, "/automation/settings/plugins/:id",
       MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Plugin, :show},
      {:live, "/automation/people", MishkaAutomationWeb.Live.Admin.Dashboard.People.Index,
       :index},
      {:live, "/automation/people/:id", MishkaAutomationWeb.Live.Admin.Dashboard.People.Show,
       :show},
      {:live, "/automation/projects", MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index,
       :index},
      {:live, "/automation/knowledge", MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Index,
       :index},
      {:live, "/automation/knowledge/notes/:id",
       MishkaAutomationWeb.Live.Admin.Dashboard.Knowledge.Note, :show},
      {:live, "/automation/bots", MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Index, :index},
      {:live, "/automation/bots/teams", MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team,
       :index},
      {:live, "/automation/bots/teams/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Team,
       :show},
      # Before the platforms: the page where a person plays everybody in the practice chat.
      {:live, "/automation/bots/channels/practice/chat",
       MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Practice, :show},
      {:live, "/automation/bots/channels/:platform",
       MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Show, :show},
      {:live, "/automation/bots/channels/:platform/connect",
       MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Connect, :connect},
      {:live, "/automation/bots/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Bots.Show, :show},
      {:live, "/automation/agents", MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Index,
       :index},
      {:live, "/automation/agents/jobs/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Job,
       :show},
      {:live, "/automation/agents/machines/:id",
       MishkaAutomationWeb.Live.Admin.Dashboard.Agents.Machine, :show},
      {:live, "/automation/checks", MishkaAutomationWeb.Live.Admin.Dashboard.Checks.Index,
       :index},
      {:live, "/automation/evals", MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Index, :index},
      {:live, "/automation/evals/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Evals.Suite,
       :show},
      {:live, "/automation/hub", MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Index, :index},
      {:live, "/automation/hub/clients", MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Clients,
       :index},
      {:live, "/automation/hub/clients/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Client,
       :show},
      {:live, "/automation/hub/servers/:id", MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Server,
       :show},
      {:live, "/automation/hub/site-servers/:key",
       MishkaAutomationWeb.Live.Admin.Dashboard.Hub.SiteServer, :show},
      {:live, "/automation/hub/mcps/:key", MishkaAutomationWeb.Live.Admin.Dashboard.Hub.Mcp,
       :show},
      {:get, "/automation/hub/servers/:id/sign_in", MishkaAutomationWeb.Hub.SignInController,
       :start},
      {:get, "/automation/hub/sign_in/back", MishkaAutomationWeb.Hub.SignInController, :back},
      # Track A: the file of a runs export, for the person who asked for it (the core's
      # DownloadController, under RunExport's read policy)
      MishkaCmsCoreWeb.DownloadController.route(
        "/automation/runs/exports/:id",
        MishkaAutomation.RunExport,
        {MishkaAutomation.Run.Export, :file}
      ),
      MishkaCmsCoreWeb.DownloadController.route(
        "/automation/trust/ledger/exports/:id",
        MishkaAutomation.LedgerExport,
        {MishkaAutomation.Trust.LedgerFile, :file}
      ),
      MishkaCmsCoreWeb.DownloadController.route(
        "/automation/control/log/exports/:id",
        MishkaAutomation.LogExport,
        {MishkaAutomation.Run.LogFile, :file}
      ),
      MishkaCmsCoreWeb.DownloadController.route(
        "/automation/evals/:id/cases",
        MishkaAutomation.EvalSuite,
        {MishkaAutomation.Evals.CasesFile, :file}
      ),
      MishkaCmsCoreWeb.DownloadController.route(
        "/automation/agents/submits/:id",
        MishkaAutomation.CodingSubmit,
        {MishkaAutomation.Coding.Checks, :file}
      )
    ]
  end

  def routes(:admin_standalone), do: builder(MishkaAutomation.Application.builder?())

  # Track E: a webhook trigger's address, mounted by the host's `:extension_api` pipeline (the
  # site from the host, no CSRF, no sign-in): the call proves itself
  # (`MishkaAutomationWeb.Triggers.WebhookController`). The MCP hub's address and the OAuth
  # sign-in's (#174, #175) prove themselves too (`MishkaAutomationWeb.Hub.HubController`), and so
  # does the runner of a paired machine (#71). Phoenix writes no line with the parameters of a call
  # that holds a token, a code or a tool's arguments (`log: false`): the hub keeps its own log.
  def routes(:api) do
    [
      {:post, "/webhooks/automation/:id/:token", MishkaAutomationWeb.Triggers.WebhookController,
       :receive, private: %{accepts: :any}},
      {:get, "/webhooks/automation/answers/:token",
       MishkaAutomationWeb.Triggers.WebhookController, :ask, private: %{accepts: :any}},
      {:post, "/webhooks/automation_:platform/:token",
       MishkaAutomationWeb.Channels.DoorController, :receive, private: %{accepts: :any}},
      {:post, "/mcp/:group", @hub, :post, private: %{accepts: :any}, log: false},
      {:get, "/mcp/:group", @hub, :other, private: %{accepts: :any}},
      {:delete, "/mcp/:group", @hub, :other, private: %{accepts: :any}},
      {:get, "/.well-known/oauth-protected-resource/mcp", @hub, :resource_metadata,
       private: %{accepts: :any}},
      {:get, "/.well-known/oauth-protected-resource/mcp/:group", @hub, :resource_metadata,
       private: %{accepts: :any}},
      {:get, "/.well-known/oauth-authorization-server", @oauth, :metadata,
       private: %{accepts: :any}},
      {:post, "/oauth/token", @oauth, :token, private: %{accepts: :any}, log: false},
      {:post, "/oauth/revoke", @oauth, :revoke, private: %{accepts: :any}, log: false},
      {:post, "/oauth/register", @oauth, :register, private: %{accepts: :any}},
      {:post, "/automation/runner/pair", @runner, :pair, private: %{accepts: :any}, log: false},
      {:post, "/automation/runner/poll", @runner, :poll, private: %{accepts: :any}, log: false},
      {:post, "/automation/runner/report", @runner, :report,
       private: %{accepts: :any}, log: false},
      {:post, "/automation/runner/patch", @runner, :patch, private: %{accepts: :any}, log: false},
      {:post, "/automation/runner/checked", @runner, :checked,
       private: %{accepts: :any}, log: false},
      {:post, "/automation/coding/submits/:token", @runner, :hand_in,
       private: %{accepts: :any}, log: false}
    ]
  end

  # The consent page of the MCP hub's OAuth sign-in (#175), in the host's page scope: the site's
  # own address, the person signed in there, CSRF on its form
  # (`MishkaAutomationWeb.Hub.ConsentController`). So is the page where a person gets a link code of
  # their own (#48), which is for people who may not enter the admin too.
  def routes(:public) do
    [
      {:get, "/oauth/authorize", @consent, :show},
      {:post, "/oauth/authorize", @consent, :answer},
      {:get, "/automation/link", @link, :show, log: false},
      {:post, "/automation/link", @link, :claim, log: false}
    ]
  end

  def routes(_type), do: []

  defp builder(true) do
    [
      {:live, "/automation/workflows/:id/edit", MishkaCmsBuilderWeb.Live.BuilderLive,
       :"automation.workflow"}
    ]
  end

  defp builder(false), do: []

  @doc "The address of one workflow's page, on its tab `tab` when one is given (`?tab=runs`)."
  @spec workflow_path(String.t(), String.t() | nil) :: String.t()
  def workflow_path(workflow_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/workflows/#{workflow_id}", tab)

  @doc "Whether `path` is an admin page of Automation; false for another page and for none."
  @spec automation?(String.t() | nil) :: boolean()
  def automation?("/admin/dashboard/automation"), do: true
  def automation?("/admin/dashboard/automation/" <> _page), do: true
  def automation?(_path), do: false

  @doc "The address of the Workflows list."
  @spec workflows_path() :: String.t()
  def workflows_path, do: "/admin/dashboard/automation/workflows"

  @doc """
  The address of the Workflows list with its filters in `query` (`state`, `project`, `level`, as
  the list names them in its address), or its "New workflow" window open (`new: "1"`).
  """
  @spec workflows_path(keyword()) :: String.t()
  def workflows_path([]), do: workflows_path()
  def workflows_path(query), do: workflows_path() <> "?" <> URI.encode_query(query)

  @doc """
  The address of the Runs list with its filters in `query`, a keyword list or a map (`state`,
  `range`, as the list names them in its address).
  """
  @spec runs_path(keyword() | %{optional(atom() | String.t()) => term()}) :: String.t()
  def runs_path(query \\ [])
  def runs_path([]), do: "/admin/dashboard/automation/runs"
  def runs_path(query), do: runs_path() <> "?" <> URI.encode_query(query)

  @doc "The address of Decisions, on the card `card_id` when one is given."
  @spec decisions_path(String.t() | nil) :: String.t()
  def decisions_path(card_id \\ nil)
  def decisions_path(nil), do: "/admin/dashboard/automation/decisions"

  def decisions_path(card_id),
    do: decisions_path() <> "?" <> URI.encode_query(%{"card" => card_id})

  @doc "The address of the Overview, the Automation dashboard."
  @spec overview_path() :: String.t()
  def overview_path, do: "/admin/dashboard/automation"

  @doc """
  The address of the Control room: the live map and the log, with its focus, filters and trace in
  `query` when given.
  """
  @spec control_path(keyword() | map()) :: String.t()
  def control_path(query \\ [])
  def control_path(query) when query in [[], %{}], do: "/admin/dashboard/automation/control"
  def control_path(query), do: control_path() <> "?" <> URI.encode_query(query)

  @doc "The address of one person's page in Automation, on its tab `tab` when one is given."
  @spec person_path(String.t(), String.t() | nil) :: String.t()
  def person_path(user_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/people/#{user_id}", tab)

  @doc """
  The address of People: who made what, who has to answer which cards and what each may do, with
  its words, project and kind in `query` when given.
  """
  @spec people_path(keyword() | map()) :: String.t()
  def people_path(query \\ [])

  def people_path(query) when query == [] or query == %{},
    do: "/admin/dashboard/automation/people"

  def people_path(query), do: "/admin/dashboard/automation/people?" <> URI.encode_query(query)

  @doc "The address of the Runs list of one workflow (its `workflow` filter)."
  @spec workflow_runs_path(String.t()) :: String.t()
  def workflow_runs_path(workflow_id),
    do: "/admin/dashboard/automation/runs?" <> URI.encode_query(%{"workflow" => workflow_id})

  @doc """
  The address of the CMS's Users page, where a person's CMS permissions are given and taken (all
  of Automation, `admin:dashboard:automation:settings`, the permission area).
  """
  @spec cms_users_path() :: String.t()
  def cms_users_path, do: "/admin/dashboard/account/users"

  @doc """
  The address of the CMS's Users page with only the people of `site_id` who hold the permission of
  `permission_id` or a wildcard above it; with no site, the masters who do.
  """
  @spec cms_users_path(String.t() | nil, String.t() | nil) :: String.t()
  def cms_users_path(site_id, permission_id) do
    query = %{"users_filter_site_id" => site_id || "__nil__"}
    query = if permission_id, do: Map.put(query, "users_filter_holds", permission_id), else: query
    cms_users_path() <> "?" <> URI.encode_query(query)
  end

  @doc "The address of Automation's Settings page, on its part `section` when one is given."
  @spec settings_path(String.t() | nil) :: String.t()
  def settings_path(section \\ nil)
  def settings_path(nil), do: "/admin/dashboard/automation/settings"

  def settings_path(section),
    do: "/admin/dashboard/automation/settings?" <> URI.encode_query(%{"section" => section})

  @doc "The address of the card `id` of one section of the settings: the page opens scrolled to it."
  @spec settings_path(String.t(), String.t()) :: String.t()
  def settings_path(section, id), do: settings_path(section) <> "#" <> id

  @doc """
  The address of one connection's page, by its slug (`/settings/connections/warehouse-api`).

    * `tab:` opens it on that tab (`?tab=calls`);
    * `site: true` names the connection's site (`?site=<site_id>`), for a reader who sees every
      site (a master on All sites, a note in a bell): two sites may hold the same slug, and the page
      reads it in the site the link names. A site user's page reads only its own site whatever
      the link says;
    * `from:` names what the reader came from when it uses more than one connection
      (`"workflow:<id>"`, `"provider:<id>"`, `?from=`): the page then offers a switch between
      them (`MishkaAutomationWeb.Settings.Connections.came_from/3`).

  An address with the connection's id in place of its slug still opens it, at its slug.
  """
  @spec connection_path(
          %{:slug => String.t(), :site_id => String.t() | nil, optional(atom()) => term()},
          keyword()
        ) :: String.t()
  def connection_path(%{slug: slug, site_id: site_id}, opts \\ []) do
    path =
      "/admin/dashboard/automation/settings/connections/" <>
        URI.encode(slug, &URI.char_unreserved?/1)

    query =
      Enum.reject(
        [tab: opts[:tab], site: opts[:site] == true && site_id, from: opts[:from]],
        fn {_key, value} -> value in [nil, false, ""] end
      )

    case query do
      [] -> path
      query -> path <> "?" <> URI.encode_query(query)
    end
  end

  @doc "The address of one model provider's page, on its tab `tab` when one is given."
  @spec provider_path(String.t(), String.t() | nil) :: String.t()
  def provider_path(id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/settings/providers/#{URI.encode(id)}", tab)

  @doc "The address of one plugin's page, on its tab `tab` when one is given."
  @spec plugin_path(String.t(), String.t() | nil) :: String.t()
  def plugin_path(id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/settings/plugins/#{URI.encode(id)}", tab)

  @doc """
  The address of Autonomy levels (#168), with `query` as its address keeps it: `tab` (`requests`,
  `history`, `levels`, `never`), and History's `q`, `kind` and `by_itself` (`today`,
  `this_month`).
  """
  @spec trust_path(keyword()) :: String.t()
  def trust_path(query \\ [])
  def trust_path([]), do: "/admin/dashboard/automation/trust"
  def trust_path(query), do: "/admin/dashboard/automation/trust?" <> URI.encode_query(query)

  @doc "The address of the MCP hub's page (#36), with `query` as its address keeps it (`clients`, `kind`)."
  @spec hub_path(keyword()) :: String.t()
  def hub_path(query \\ [])
  def hub_path([]), do: "/admin/dashboard/automation/hub"
  def hub_path(query), do: "/admin/dashboard/automation/hub?" <> URI.encode_query(query)

  @doc "The address of the hub's list of every client, with `query` as its address keeps it (`state`, `q`)."
  @spec hub_clients_path(keyword()) :: String.t()
  def hub_clients_path(query \\ [])
  def hub_clients_path([]), do: "/admin/dashboard/automation/hub/clients"

  def hub_clients_path(query),
    do: "/admin/dashboard/automation/hub/clients?" <> URI.encode_query(query)

  @doc "The address of one client of the MCP hub (#67), on its tab `tab` when one is given."
  @spec hub_client_path(String.t(), String.t() | nil) :: String.t()
  def hub_client_path(client_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/hub/clients/#{URI.encode(client_id)}", tab)

  @doc """
  The address of one MCP of the hub (#188), built in or made on a site, by its key, with `query`
  (`tab:`, and `site:` for a master on All sites, whose made MCPs of one key may be on several
  sites).
  """
  @spec hub_mcp_path(String.t(), keyword()) :: String.t()
  def hub_mcp_path(key, query \\ []),
    do: with_query("/admin/dashboard/automation/hub/mcps/" <> URI.encode(key), query)

  @doc """
  The address of Knowledge (#39, #233), with `query` (`scope`, `kind`, `q`, `mem`, `by`, `per`)
  in it, its empty values left out.
  """
  @spec knowledge_path(map() | keyword()) :: String.t()
  def knowledge_path(query \\ [])

  def knowledge_path(query) do
    case query |> Enum.reject(fn {_name, value} -> value in [nil, ""] end) |> Enum.sort() do
      [] -> "/admin/dashboard/automation/knowledge"
      kept -> "/admin/dashboard/automation/knowledge?" <> URI.encode_query(kept)
    end
  end

  @doc "The address of one note of Knowledge (#68, #234), on its tab `tab` when one is given."
  @spec knowledge_note_path(String.t(), String.t() | nil) :: String.t()
  def knowledge_note_path(note_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/knowledge/notes/#{URI.encode(note_id)}", tab)

  @doc "The Bots page (#38), with its search (`q`) and its view (`state`) when given."
  @spec bots_path(keyword() | [{String.t(), String.t()}]) :: String.t()
  def bots_path(query \\ [])
  def bots_path([]), do: "/admin/dashboard/automation/bots"
  def bots_path(query), do: "/admin/dashboard/automation/bots?" <> URI.encode_query(query)

  @doc "The page of one bot (#59), on its tab when given."
  @spec bot_path(String.t(), String.t() | nil) :: String.t()
  def bot_path(bot_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/bots/#{URI.encode(bot_id)}", tab)

  @doc "The address of the teams of bots (#58) with none named: it leads to the list of the bots."
  @spec teams_path() :: String.t()
  def teams_path, do: "/admin/dashboard/automation/bots/teams"

  @doc "The page of one team of bots (#58), on its tab when given."
  @spec team_path(String.t(), String.t() | nil) :: String.t()
  def team_path(team_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/bots/teams/#{URI.encode(team_id)}", tab)

  @doc "The page of a site's accounts on one chat platform, by the platform's key (#60)."
  @spec channel_path(String.t(), String.t() | nil) :: String.t()
  def channel_path(platform, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/bots/channels/#{URI.encode(platform)}", tab)

  @doc "The page of the site where a person gets a link code of their own, with the code they were given (#48)."
  @spec link_path(String.t() | nil) :: String.t()
  def link_path(code) when code in [nil, ""], do: "/automation/link"
  def link_path(code), do: "/automation/link?" <> URI.encode_query(%{"code" => code})

  @doc "Where a site connects its account on one chat platform (#61)."
  @spec channel_connect_path(String.t()) :: String.t()
  def channel_connect_path(platform),
    do: "/admin/dashboard/automation/bots/channels/#{URI.encode(platform)}/connect"

  @doc "The Coding agents page (#40), with its repository (`repo`) and `mine` when given."
  @spec agents_path(keyword() | [{String.t(), String.t()}]) :: String.t()
  def agents_path(query \\ [])
  def agents_path([]), do: "/admin/dashboard/automation/agents"
  def agents_path(query), do: "/admin/dashboard/automation/agents?" <> URI.encode_query(query)

  @doc "The page of one task of a coding agent (#70), on its tab when given."
  @spec coding_job_path(String.t(), String.t() | nil) :: String.t()
  def coding_job_path(task_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/agents/jobs/#{URI.encode(task_id)}", tab)

  @doc "What an agent handed in, as a file (`MishkaAutomation.Coding.Checks.file/1`)."
  @spec coding_patch_path(String.t()) :: String.t()
  def coding_patch_path(submit_id),
    do: "/admin/dashboard/automation/agents/submits/#{URI.encode(submit_id)}"

  @doc "Where an agent sends its commits: the address `tasks.submit` made for it (`MishkaAutomation.Coding.Checks`)."
  @spec coding_hand_in_path(String.t()) :: String.t()
  def coding_hand_in_path(token), do: "/automation/coding/submits/#{URI.encode(token)}"

  @doc "The page of one machine of the coding agents (#71), on its tab when given."
  @spec machine_path(String.t(), String.t() | nil) :: String.t()
  def machine_path(machine_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/agents/machines/#{URI.encode(machine_id)}", tab)

  @doc "The practice chat of a development site, where a person plays everybody in it."
  @spec practice_path() :: String.t()
  def practice_path, do: "/admin/dashboard/automation/bots/channels/practice/chat"

  @doc """
  The address of Checks and learning (#41), with its parameters in `query`: `tab` (`checks`,
  `findings`, `lessons`, `prompts`), and those the sections of that tab read.
  """
  @spec checks_path(map() | keyword()) :: String.t()
  def checks_path(query \\ []) do
    case query |> Enum.reject(fn {_name, value} -> value in [nil, ""] end) |> Enum.sort() do
      [] -> "/admin/dashboard/automation/checks"
      kept -> "/admin/dashboard/automation/checks?" <> URI.encode_query(kept)
    end
  end

  @doc """
  The tab `tab` of Checks and learning, with what its sections read in `query` (words by name). The
  browser goes to the page's tabs, so what opened is in view.
  """
  @spec checks_tab_path(String.t(), %{optional(String.t()) => String.t() | nil}) :: String.t()
  def checks_tab_path(tab, query \\ %{}),
    do: query |> Map.put("tab", tab) |> checks_path() |> Kernel.<>("#checks-tabs")

  @doc "The versions and cases of the prompt of the step `step_id` of the workflow `id`, on Checks and learning (#25)."
  @spec prompt_versions_path(String.t(), String.t()) :: String.t()
  def prompt_versions_path(id, step_id),
    do: checks_tab_path("prompts", %{"prompt" => "#{id}:#{step_id}"})

  @doc "What the checks of the workflow `id` found, whatever became of it, on Checks and learning (#41)."
  @spec findings_path(String.t()) :: String.t()
  def findings_path(id),
    do: checks_tab_path("findings", %{"findings" => "all", "workflow" => id})

  @doc "The Evals page (#43, #329), with its view (`filter`) and search (`q`) when given."
  @spec evals_path(map() | keyword() | [{String.t(), String.t()}]) :: String.t()
  def evals_path(query \\ [])
  def evals_path([]), do: "/admin/dashboard/automation/evals"
  def evals_path(query), do: "/admin/dashboard/automation/evals?" <> URI.encode_query(query)

  @doc ~s"The page of one eval suite, by its id or the part it is the suite of (`\"knowledge\"`), on its tab when given (#69, #242)."
  @spec eval_suite_path(String.t(), String.t() | nil) :: String.t()
  def eval_suite_path(part, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/evals/#{URI.encode(part)}", tab)

  @doc "The address of the file of an eval suite's cases (`MishkaAutomation.Evals.CasesFile`)."
  @spec eval_cases_path(String.t()) :: String.t()
  def eval_cases_path(suite_id), do: eval_suite_path(suite_id) <> "/cases"

  @doc "The address of one outside server of the MCP hub (#66), on its tab `tab` when one is given."
  @spec hub_server_path(String.t(), String.t() | nil) :: String.t()
  def hub_server_path(server_id, tab \\ nil),
    do: with_tab("/admin/dashboard/automation/hub/servers/#{URI.encode(server_id)}", tab)

  @doc """
  The address of one inside server of the MCP hub (#66), by its key
  (`t:MishkaAutomation.Hub.Page.Facts.server/0`), on its tab `tab` when one is given.
  """
  @spec hub_site_server_path(String.t() | :other, String.t() | nil) :: String.t()
  def hub_site_server_path(key, tab \\ nil) do
    encoded = key |> to_string() |> URI.encode(&URI.char_unreserved?/1)
    with_tab("/admin/dashboard/automation/hub/site-servers/#{encoded}", tab)
  end

  @doc "Where a person starts signing in at the outside server `server_id` with their own account."
  @spec hub_server_sign_in_path(String.t()) :: String.t()
  def hub_server_sign_in_path(server_id),
    do: "/admin/dashboard/automation/hub/servers/#{URI.encode(server_id)}/sign_in"

  @doc "Where an outside server's sign-in sends a person back, the same for every server."
  @spec hub_server_back_path() :: String.t()
  def hub_server_back_path, do: "/admin/dashboard/automation/hub/sign_in/back"

  @doc "The address of the Projects page."
  @spec projects_path() :: String.t()
  def projects_path, do: "/admin/dashboard/automation/projects"

  @doc "The address of the Templates page, on the template `key` when one is given."
  @spec templates_path(String.t() | nil) :: String.t()
  def templates_path(key \\ nil) when is_binary(key) or is_nil(key) do
    path = "/admin/dashboard/automation/templates"
    if key, do: path <> "?" <> URI.encode_query(%{"template" => key}), else: path
  end

  @doc "The address of the Templates page with the one-click window of the template `key` open."
  @spec use_template_path(String.t()) :: String.t()
  def use_template_path(key) when is_binary(key),
    do:
      "/admin/dashboard/automation/templates?" <>
        URI.encode_query(%{"template" => key, "use" => "1"})

  @doc """
  The address of one run's page, opened on a step's record (and its log) when `step:` names one
  (`?step=fetch`).
  """
  @spec run_path(String.t(), keyword()) :: String.t()
  def run_path(run_id, opts \\ []) do
    path = "/admin/dashboard/automation/runs/#{run_id}"

    case opts[:step] do
      step when is_binary(step) -> path <> "?" <> URI.encode_query(%{"step" => step})
      _none -> path
    end
  end

  @doc "The address of the file of a runs export (`MishkaAutomation.RunExport`)."
  @spec export_path(String.t()) :: String.t()
  def export_path(export_id), do: "/admin/dashboard/automation/runs/exports/#{export_id}"

  @doc "The address of the file of a ledger export (`MishkaAutomation.LedgerExport`)."
  @spec ledger_export_path(String.t()) :: String.t()
  def ledger_export_path(export_id),
    do: "/admin/dashboard/automation/trust/ledger/exports/#{export_id}"

  @doc "The address of the file of a log export (`MishkaAutomation.LogExport`)."
  @spec log_export_path(String.t()) :: String.t()
  def log_export_path(export_id),
    do: "/admin/dashboard/automation/control/log/exports/#{export_id}"

  @doc """
  The address of the Library: step types, tools and skills, with its words, filters and page in
  `query` when given.
  """
  @spec library_path(keyword() | map()) :: String.t()
  def library_path(query \\ [])

  def library_path(query) when query == [] or query == %{},
    do: "/admin/dashboard/automation/library"

  def library_path(query),
    do: "/admin/dashboard/automation/library?" <> URI.encode_query(query)

  @doc """
  The address of one tool's page, by its name (`blog:blog_post:publish`), on `tab` when given. An
  outside server's tool is one site's: `site_id` says whose, for a master on All sites.
  """
  @spec tool_path(String.t(), String.t() | nil, String.t() | nil) :: String.t()
  def tool_path(name, tab \\ nil, site_id \\ nil),
    do:
      with_query(
        "/admin/dashboard/automation/library/tools/#{URI.encode(name, &URI.char_unreserved?/1)}",
        tab: tab,
        site: if(String.starts_with?(name, "outside:"), do: site_id)
      )

  @doc """
  The address of one skill's page, by its folder's name, on `tab` when given. A site's skill is
  one site's: `site_id` says whose, for a master on All sites.
  """
  @spec skill_path(String.t(), String.t() | nil, String.t() | nil) :: String.t()
  def skill_path(slug, tab \\ nil, site_id \\ nil),
    do:
      with_query("/admin/dashboard/automation/library/skills/#{URI.encode(slug)}",
        tab: tab,
        site: site_id
      )

  @doc "The address of one step type's page, by its key (`http`, `my_extension.seo`)."
  @spec step_type_path(String.t()) :: String.t()
  def step_type_path(key), do: "/admin/dashboard/automation/library/steps/#{URI.encode(key)}"

  defp with_tab(path, tab), do: with_query(path, tab: tab)

  defp with_query(path, query) do
    case Enum.reject(query, fn {_name, value} -> value in [nil, ""] end) do
      [] -> path
      kept -> path <> "?" <> URI.encode_query(kept)
    end
  end

  @doc """
  The address of a workflow's builder, opened on a step (`step:`) or a group (`group:`) when one
  is given, in #33's words (`?step=fetch`), and with `chip:` on that chip of the step's tab
  (`?step=fetch&chip=checks`).
  """
  @spec builder_path(String.t(), keyword()) :: String.t()
  def builder_path(workflow_id, opts \\ []) do
    query =
      opts
      |> Keyword.take([:step, :chip, :group, :view])
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    path = "/admin/dashboard/automation/workflows/#{workflow_id}/edit"

    case query do
      [] -> path
      query -> path <> "?" <> URI.encode_query(query)
    end
  end

  @doc """
  Where a workflow just made opens: its builder when mishka_cms_builder is installed, else its own
  page.
  """
  @spec editor_path(String.t()) :: String.t()
  def editor_path(workflow_id),
    do: editor_path(workflow_id, MishkaAutomation.Application.builder?())

  defp editor_path(workflow_id, true), do: builder_path(workflow_id)
  defp editor_path(workflow_id, false), do: workflow_path(workflow_id)

  @doc """
  Opens the editor of a workflow just made, from a LiveView event: a page load into the builder,
  a live navigation to the workflow's own page.
  """
  @spec open_editor(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open_editor(socket, workflow_id) do
    case link_to(editor_path(workflow_id)) do
      %{href: path} -> socket |> Leave.let_go() |> Phoenix.LiveView.redirect(to: path)
      %{navigate: path} -> Phoenix.LiveView.push_navigate(socket, to: path)
    end
  end

  @doc """
  How a link reaches `path`. The builder is mishka_cms_builder's page in a `live_session` of its
  own, which LiveView cannot navigate into live, so a link to it loads the page (`href`); every
  other Automation page is reached live (`navigate`).
  """
  @spec link_to(String.t()) :: %{href: String.t()} | %{navigate: String.t()}
  def link_to(path) do
    case String.split(URI.parse(path).path || "", "/", trim: true) do
      ["admin", "dashboard", "automation", "workflows", _id, "edit"] -> %{href: path}
      _live -> %{navigate: path}
    end
  end
end
