# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.Origin do
  @moduledoc """
  "Made from <template>" on a workflow made from a template (#113): One workflow's page and the
  builder's Workflow tab draw it from the `template_key` the workflow stores
  (`MishkaAutomation.Resources.Fragments.WorkflowTemplate`).

  `read/3` looks the template up once, through `MishkaAutomation.Template.fetch/2` as the person
  who looks, and only when the workflow has a key. A template that is there gives its current name
  and its address in the gallery (`MishkaAutomationWeb.Routes.templates_path/1`); one that was
  removed, or that the person may not use, gives the name stored in the workflow's draft
  (`metadata.template_name`, else the stored key) and no address. `line/1` draws either.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template
  alias MishkaAutomationWeb.Routes

  @typedoc "What the line shows: the template's name, and its address when it is still there."
  @type t :: %{key: String.t(), name: String.t(), path: String.t() | nil}

  @doc """
  What "Made from" says for the workflow made from `template_key`, `nil` when it was made from
  none. `metadata` is the draft's, `context` is `%{actor:, site_id:}`.
  """
  @spec read(String.t() | nil, map() | nil, map()) :: t() | nil
  def read(nil, _metadata, _context), do: nil

  def read(key, metadata, context) when is_binary(key) do
    case Template.fetch(key, context) do
      {:ok, %{name: name}} -> %{key: key, name: name, path: Routes.templates_path(key)}
      :error -> %{key: key, name: stored_name(key, metadata), path: nil}
    end
  end

  defp stored_name(_key, %{"template_name" => name}) when is_binary(name) and name != "",
    do: name

  defp stored_name(key, _metadata), do: key

  @doc "The line: \"Made from\", the name, and a link to the template in the gallery when it is there."
  attr(:origin, :map, default: nil, doc: "`read/3`'s answer; nothing is drawn for nil")
  attr(:testid, :string, default: "workflow-made-from")
  attr(:class, :any, default: nil)

  def line(%{origin: nil} = assigns), do: ~H""

  def line(assigns) do
    ~H"""
    <p
      class={["m-0 text-[12.5px] font-semibold text-[#5c5a54]", @class]}
      data-testid={@testid}
    >
      {gettext("Made from")}
      <.link
        :if={@origin.path}
        navigate={@origin.path}
        target="_blank"
        class="font-bold text-[#4f4bcc] hover:underline"
        data-testid={@testid <> "-link"}
      >
        {@origin.name}
      </.link>
      <span :if={!@origin.path} class="font-bold text-[#17161a]" data-testid={@testid <> "-name"}>
        {@origin.name}
      </span>
      <span :if={!@origin.path} class="text-[11px] font-medium text-[#6f6d68]">
        {gettext("(this template is gone)")}
      </span>
    </p>
    """
  end
end
