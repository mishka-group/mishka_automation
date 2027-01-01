# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubGroups do
  @moduledoc """
  Automation's own tool groups of the MCP hub, on `"hub:groups"` like any extension's
  (`MishkaAutomation.Hub.Group`):

    * `all`: every tool, for staff, in search mode (too many to list);
    * `read`: every tool that only reads, for staff, listed in full (`mode: :full`, #185);
    * `content`: the pages, posts and documents of the CMS (the core's pages, layouts, components,
      error pages and media, Blog, Document and the page builder), for staff, listed in full;
    * `dev`: Automation's own tools (workflows, runs, decisions), for staff, listed in full;
    * `knowledge`: Knowledge (#240): `knowledge.search`, `knowledge.ask` and `knowledge.save`,
      and the actions of its memories, notes, searches and spaces, for staff, listed in full;
    * `checks`: Checks and learning (#420): the packs, the findings, the week's numbers and the lessons, with
      the run and the workflow they name, for staff, listed in full;
    * `account`: the tools an extension opens to every signed-in user of a site (their own
      orders, their own downloads), for site users when the site allows them (#176); only the
      ones that read (`reads_only`), so a buyer's key never changes anything; in search mode.

  A group listed in full is listed only while its tools fit what one list may cost a model
  (`MishkaAutomation.Hub.Protocol.Full.budget/1`, a host option); over it, as Read only, Content
  and Automation are on a CMS with its extensions, it is searched like `all`
  (`MishkaAutomation.Hub.Protocol.Full.as_listed/3`), and every page says search.

  Their labels are translated where they are drawn.
  """

  use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  @core_content ~w(runtime:page runtime:page_draft runtime:layout runtime:layout_draft
                   runtime:component runtime:error_page runtime:error_page_draft runtime:media
                   runtime:media_category receipts.read receipts.recent)

  @knowledge ~w(automation:knowledge_memory automation:knowledge_note automation:knowledge_item
                automation:knowledge_search automation:knowledge_read automation:knowledge_note_day
                automation:knowledge_space)

  @checks ~w(runs.read workflows.read)

  @impl true
  def call(%{groups: groups} = data) when is_list(groups),
    do: {:reply, %{data | groups: groups ++ groups()}}

  def call(data), do: {:reply, data}

  @doc "The groups this plugin adds."
  @spec groups() :: [map()]
  def groups,
    do: [
      %{
        key: "all",
        label: gettext_noop("Everything"),
        summary: gettext_noop("Every tool you may use on this site."),
        holds: :all
      },
      %{
        key: "read",
        mode: :full,
        label: gettext_noop("Read only"),
        summary: gettext_noop("Every tool that only reads."),
        holds: :reads
      },
      %{
        key: "content",
        mode: :full,
        label: gettext_noop("Content"),
        summary: gettext_noop("Pages, posts and documents."),
        apps: [:mishka_cms_core, :mishka_blog, :mishka_document, :mishka_cms_builder],
        also: @core_content
      },
      %{
        key: "dev",
        mode: :full,
        label: gettext_noop("Automation"),
        summary: gettext_noop("Workflows, runs and decisions."),
        apps: [:mishka_automation]
      },
      %{
        key: "knowledge",
        mode: :full,
        label: gettext_noop("Knowledge"),
        summary: gettext_noop("Search, ask and keep notes."),
        also: @knowledge
      },
      %{
        key: "checks",
        mode: :full,
        label: gettext_noop("Checks and learning"),
        summary: gettext_noop("What the checks found, and the lessons."),
        also: @checks
      },
      %{
        key: "account",
        label: gettext_noop("My account"),
        summary: gettext_noop("What a signed-in user of the site may see of their own things."),
        open_to: :site_user,
        reads_only: true
      }
    ]
end
