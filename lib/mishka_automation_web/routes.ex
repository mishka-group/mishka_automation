# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Routes do
  @moduledoc """
  Mishka Automation's routes, mounted by the CMS through `MishkaCmsCore.ExtensionRouter`: the host
  lists `MishkaAutomationWeb` in `config :mishka_cms_core, extensions: [...]`, and its router's
  `extension_routes(:admin)` puts each `:admin` route under `/admin/dashboard`, behind sign-in.

  Every page here is also an item of `MishkaAutomationWeb.SidebarMenu`, which holds its gate.

  The workflow builder (#33) is mishka_cms_builder's page opened on Automation's editor kind
  (`MishkaAutomationWeb.Builder.WorkflowKind`): an `:admin_standalone` route to the builder's
  `BuilderLive` with the kind's key as its action, so Automation draws no editor page of its own.
  It is routed only when the builder is installed.
  """

  @behaviour MishkaCmsCore.ExtensionRouter

  @impl true
  def routes(:admin) do
    [
      {:live, "/automation", MishkaAutomationWeb.Live.Admin.Dashboard.Home.Index, :index},
      {:live, "/automation/workflows", MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Index,
       :index}
    ]
  end

  def routes(:admin_standalone), do: builder(MishkaAutomation.Application.builder?())

  def routes(_type), do: []

  defp builder(true) do
    [
      {:live, "/automation/workflows/:id/edit", MishkaCmsBuilderWeb.Live.BuilderLive,
       :"automation.workflow"}
    ]
  end

  defp builder(false), do: []

  @doc """
  The address of a workflow's builder, opened on a step (`step:`) or a group (`group:`) when one
  is given, in #33's words (`?step=fetch`).
  """
  @spec builder_path(String.t(), keyword()) :: String.t()
  def builder_path(workflow_id, opts \\ []) do
    query =
      opts
      |> Keyword.take([:step, :group, :view])
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)

    path = "/admin/dashboard/automation/workflows/#{workflow_id}/edit"

    case query do
      [] -> path
      query -> path <> "?" <> URI.encode_query(query)
    end
  end
end
