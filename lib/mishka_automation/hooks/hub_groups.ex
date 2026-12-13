# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubGroups do
  @moduledoc """
  Automation's own tool groups of the MCP hub, on `"hub:groups"` like any extension's
  (`MishkaAutomation.Hub.Group`):

    * `all`: every tool, for staff, in search mode (too many to list);
    * `read`: every tool that only reads, for staff, every one listed (`mode: :full`, #185);
    * `content`: the pages, posts and documents of the CMS (the core, Blog, Document and the page
      builder), for staff, every one listed;
    * `dev`: Automation's own tools (workflows, runs, decisions), for staff, every one listed;
    * `account`: the tools an extension opens to every signed-in user of a site (their own
      orders, their own downloads), for site users when the site allows them (#176); only the
      ones that read (`reads_only`), so a buyer's key never changes anything; in search mode.

  Their labels are translated where they are drawn.
  """

  use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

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
        apps: [:mishka_cms_core, :mishka_blog, :mishka_document, :mishka_cms_builder]
      },
      %{
        key: "dev",
        mode: :full,
        label: gettext_noop("Automation"),
        summary: gettext_noop("Workflows, runs and decisions."),
        apps: [:mishka_automation]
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
