# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderEditTool do
  @moduledoc """
  What the hub says of the page builder's edit tool, `builder:document:apply`, on `"hub:tools"`: a
  summary that names what each kind of edit takes, and as its `example` a call with one short edit
  of every kind (`examples/0`, `MishkaCmsCore.Runtime.Authoring.Op.kinds/0`), which `describe_tool`
  shows. The builder's own words name the kinds and not what each takes. On a host without the page
  builder it adds nothing.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  @node "n1a2b3c4d"

  @examples [
    %{kind: "insert", parent_id: @node, index: 0, template: "<p>Hello</p>"},
    %{kind: "move", node_id: @node, parent_id: "root", index: 2},
    %{kind: "delete", node_id: @node},
    %{kind: "duplicate", node_id: @node},
    %{kind: "set_attr", node_id: @node, name: "href", value: "/about"},
    %{kind: "delete_attr", node_id: @node, name: "title"},
    %{kind: "set_text", node_id: @node, text: "New words"},
    %{kind: "set_style", node_id: @node, bucket: "base", prop: "color", value: "#222"},
    %{kind: "reset_styles", node_id: @node, bucket: "base"},
    %{kind: "wrap", node_id: @node, tag: "div"},
    %{kind: "wrap_many", node_ids: [@node, "n5e6f7g8h"], tag: "section"},
    %{kind: "unwrap", node_id: @node}
  ]

  @impl true
  def call(data), do: {:reply, Map.update(data, :tools, tools(), &(&1 ++ tools()))}

  @doc "One edit of each kind, as `ops` takes it."
  @spec examples() :: [map()]
  def examples, do: @examples

  @doc "What this plugin adds: the facts of the builder's tool, none without the builder."
  @spec tools() :: [map()]
  def tools do
    case Code.ensure_loaded?(MishkaCmsBuilder.AgentDocument) do
      true ->
        [
          %{
            name: "builder:document:apply",
            summary: summary(),
            example: %{
              "input" => %{
                "source" => "page",
                "id" => "<id from a read>",
                "label" => "What the change is, in a few words",
                "ops" => @examples,
                "dry_run" => true
              }
            }
          }
        ]

      false ->
        []
    end
  end

  # What each kind takes, in the 500 letters a summary may have.
  defp summary,
    do:
      gettext_noop(
        "Changes a page, layout or error page's draft, or a component's open editor, by ops, all or none; a person publishes it. Each op has a kind and node_id (a data-node-id of your last read): set_text text; set_attr name, value; delete_attr name; set_style bucket, prop, value; reset_styles bucket; insert template, parent_id, index; move parent_id, index; wrap tag; wrap_many node_ids, tag; delete; duplicate; unwrap. dry_run true only tries it. describe_tool shows one of each."
      )
end
