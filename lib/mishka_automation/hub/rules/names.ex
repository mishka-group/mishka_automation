# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.Names do
  @moduledoc """
  The names that mean one act (#302): a rule on one of them holds for all of them, since a person
  who forbids "start a workflow" means the act and not one spelling of it.

      Names.of("runs.start")
      #=> ["runs.start", "automation:run:start", "flow.subflow"]

  A name is a hub tool's, a step type's key or a script function's. Every place a person rules on a
  tool reads this one table, and asks nothing of the database for it:

    * a site's "Never allowed" (`MishkaAutomation.BlockRule.blocks?/2`), at the hub's door, before a
      step and in a script;
    * a hub rule (`MishkaAutomation.Hub.Rule.covers?/3`);
    * the Library's choice and its "Turn it off", kept for every name when one is set
      (`MishkaAutomation.Settings.StandIns.tool_setting/3`).

  Two tools that run the same action of the same resource belong here, and so does a step type or a
  script function that does what a tool does under another name. One with the tool's own name
  (`knowledge.search`, `knowledge.save`) needs no line. A read by id and its list are one act here,
  as `workflows.read` and `workflows.list` are one action. The media library is such a read: its
  tools hand on a file's address and the Read a file step (`knowledge.read_file`) its words, so a
  file nobody may read through one is not read through the other. `rule_names_test.exs` walks the catalogue,
  the step types and the script functions, and fails on one nobody decided on.

  Left apart on purpose:

    * `workflows.dry_run` and `workflows.try` run `Run :start` too, always in the sandbox: a try,
      not a start;
    * `automation:run:start_from` runs a failed run again from the step it failed at, which is its
      own action, and always asks a person.
  """

  @acts [
    ["runs.start", "automation:run:start", "flow.subflow"],
    [
      "workflows.list",
      "workflows.read",
      "automation:workflow:list",
      "automation.workflows.list"
    ],
    ["workflows.dry_run", "workflows.try"],
    ["runs.read", "automation:run:list", "automation.runs.list"],
    [
      "runtime:media:read",
      "runtime:media:get",
      "runtime:media:by_type",
      "runtime:media:by_category",
      "media.find",
      "knowledge.read_file"
    ],
    ["runtime:page_draft:update", "page.details"],
    ["runtime:page:read", "pages.find"],
    ["runtime:component:create", "components.add"]
  ]

  @names for act <- @acts, name <- act, into: %{}, do: {name, [name | List.delete(act, name)]}

  @doc "Each act with more than one name, as its names."
  @spec acts() :: [[String.t()]]
  def acts, do: @acts

  @doc "Every name of the act `name` is one of, `name` first; `[name]` for an act with one name."
  @spec of(String.t()) :: [String.t()]
  def of(name), do: Map.get(@names, name, [name])

  @doc """
  The names a rule holds for only because they mean the same as one it names: what a page says
  beside a rule. `named?` says whether the rule names one by itself.

      Names.beside(&(&1 == "runs.start"))
      #=> ["automation:run:start", "flow.subflow"]
  """
  @spec beside((String.t() -> boolean())) :: [String.t()]
  def beside(named?) when is_function(named?, 1) do
    Enum.flat_map(@acts, fn act ->
      case Enum.split_with(act, named?) do
        {[], _apart} -> []
        {_named, others} -> others
      end
    end)
  end
end
