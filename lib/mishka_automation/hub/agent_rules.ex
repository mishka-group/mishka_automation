# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRules do
  @rule %Spark.Dsl.Entity{
    name: :rule,
    describe: """
    What an agent may do with one or more actions of this resource, through the MCP hub: ask a
    person first (`:ask`), leave it to a person (`:person`, with the line the hub shows and
    answers), or never (`:never`). A person on a page is never stopped by it.
    """,
    examples: [
      "rule :refund, :person, line: gettext_noop(\"Refund an order\")",
      "rule [:cancel, :ship], :ask",
      "rule :permanent_destroy, :never"
    ],
    target: MishkaAutomation.Hub.AgentRules.Rule,
    args: [:actions, :cap],
    schema: [
      actions: [
        type: {:wrap_list, :atom},
        required: true,
        doc: "The action or actions the rule is on."
      ],
      cap: [
        type: {:one_of, [:ask, :person, :never]},
        required: true,
        doc: "`:ask`, `:person` or `:never`."
      ],
      line: [
        type: :string,
        doc: """
        What a person does here, in a few words: the hub's line and the agent's answer. Write it
        as `gettext_noop("...")` in a module that uses `Gettext, backend: MishkaCmsCore.Gettext`,
        so `mix gettext.extract` and `mix mishka_cms_core.gettext.collect` find it; the hub
        translates it where it shows it.
        """
      ]
    ]
  }

  @agent_rules %Spark.Dsl.Section{
    name: :agent_rules,
    describe: """
    The rules for agents that call this resource's actions through the MCP hub (#193, ADR 0023).
    Each rule becomes a policy put before every other one, bypasses included, that forbids the
    action for a call carrying the hub's context (`MishkaAutomation.Hub.Checks.Agent`), and the
    hub reads the same rule (`source: :ash`) to list and answer the tool.
    """,
    examples: [
      """
      agent_rules do
        rule :refund, :person, line: gettext_noop("Refund an order")
        rule [:cancel, :ship], :ask
      end
      """,
      """
      agent_rules do
        open [:public_list, :public_get]
      end
      """
    ],
    schema: [
      open: [
        type: {:wrap_list, :atom},
        default: [],
        doc: """
        The actions a stranger may call through an MCP open to anyone (#188 stage 7, ADR 0024).
        With a list, a policy put before every other one forbids every other action of the
        resource for a call through an open MCP (`MishkaAutomation.Hub.Checks.Anyone`), and the
        hub drops a tool open to anyone of any other action. Empty: no such wall.
        """
      ]
    ],
    entities: [@rule]
  }

  @moduledoc """
  The rules for agents an Ash resource keeps with its actions (#193, ADR 0023): the final word,
  since a rule here holds even when every other step of the hub is skipped.

      defmodule MyShop.Order do
        use Ash.Resource,
          domain: MyShop,
          authorizers: [Ash.Policy.Authorizer],
          extensions: [MishkaAutomation.Hub.AgentRules]

        use Gettext, backend: MishkaCmsCore.Gettext

        agent_rules do
          rule :refund, :person, line: gettext_noop("Refund an order")
          rule [:cancel, :ship], :ask
          rule :permanent_destroy, :never
        end
      end

  Each rule adds, before every other policy, the policy written by hand as:

      policy action(:refund) do
        forbid_if {MishkaAutomation.Hub.Checks.Agent, cap: :person}
        authorize_if always()
      end

  So the rule only forbids, and only a call through the hub: the other policies of the action
  still decide everything else. A rule on an action no other policy covers would let that
  action through for everyone, so the verifier refuses it
  (`MishkaAutomation.Hub.AgentRules.Verifier`).

  `open [...]` names the actions a stranger may call through an MCP open to anyone (#188 stage
  7, ADR 0024) and adds, before every other policy, the policy written by hand as:

      policy {MishkaAutomation.Hub.Checks.Anyone, except: [:public_list, :public_get]} do
        forbid_if always()
      end

  It applies only to a call through an open MCP, so it never opens an action to anyone else.

  The hub reads a tool's rule from the compiled resource with
  `MishkaAutomation.Hub.AgentRules.Info.hub_rules/3`, no query.

  <!--- ash-hq-hide-start --> <!--- -->

  ## DSL Documentation

  ### Index

  #{Spark.Dsl.Extension.doc_index([@agent_rules])}

  ### Docs

  #{Spark.Dsl.Extension.doc([@agent_rules])}
  <!--- ash-hq-hide-stop --> <!--- -->
  """

  use Spark.Dsl.Extension,
    sections: [@agent_rules],
    transformers: [MishkaAutomation.Hub.AgentRules.Transformer],
    verifiers: [MishkaAutomation.Hub.AgentRules.Verifier]
end
