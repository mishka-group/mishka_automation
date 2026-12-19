# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AgentRulesTest do
  @moduledoc """
  Ash is the final word (#193, stage 5): a rule an action declares with
  `MishkaAutomation.Hub.AgentRules` forbids the action for a call that carries the hub's context
  even when the hub's catalogue and rules are skipped, a master's bypass included; it never stops
  the same person on a page; `:ask` runs only once approved; a nested action is refused; the hub
  lists and answers the same rule with `source: :ash`; and the rule's context cannot be forged
  through a call's arguments.
  """
  # The test tools are a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{AgentRules, Call, Caller, Catalog, Rules}
  alias MishkaAutomation.Test.Hooks.HubDeskTools
  alias MishkaAutomation.Test.HubDesk.Ticket
  alias MishkaCmsCore.Install.Extensions

  @hub %{hub: %{client_id: nil, client_name: "Agent", group: "all", read_only: false}}

  setup do
    :ok = plug_in("hub:tools", HubDeskTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    staff = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    master = create_user_with_permissions!(["admin:dashboard:*"])

    {:ok, ticket} =
      Ticket
      |> Ash.Changeset.for_create(:open, %{site_id: site.id, title: "Printer"}, tenant: site.id)
      |> Ash.create(authorize?: false)

    %{site: site, staff: staff, master: master, ticket: ticket}
  end

  defp update(ctx, action, actor, shared) do
    ctx.ticket
    |> Ash.Changeset.for_update(action, %{},
      actor: actor,
      tenant: ctx.site.id,
      context: shared && %{shared: shared}
    )
    |> Ash.update()
  end

  defp caller(ctx, user \\ nil) do
    {:ok, caller} =
      Caller.builder(%{
        user: user || ctx.staff,
        site_id: ctx.site.id,
        group: "all",
        read_only: false
      })

    caller
  end

  describe "the policy, with the hub's own steps skipped" do
    test "a person's action is forbidden through the hub, a master's bypass included", ctx do
      assert {:error, %Ash.Error.Forbidden{}} = update(ctx, :close, ctx.staff, @hub)
      assert {:error, %Ash.Error.Forbidden{}} = update(ctx, :close, ctx.master, @hub)

      assert {:error, %Ash.Error.Forbidden{}} =
               ctx.ticket
               |> Ash.Changeset.for_destroy(:wipe, %{},
                 actor: ctx.master,
                 tenant: ctx.site.id,
                 context: %{shared: @hub}
               )
               |> Ash.destroy()
    end

    test "the same person on a page is never stopped by it", ctx do
      assert {:ok, %{closed: true}} = update(ctx, :close, ctx.staff, nil)
      assert {:ok, %{escalated: true}} = update(ctx, :escalate, ctx.master, nil)
    end

    test "Asks first is forbidden until a person approved this very call", ctx do
      assert {:error, %Ash.Error.Forbidden{}} = update(ctx, :escalate, ctx.staff, @hub)

      approved = put_in(@hub, [:hub, :approved], true)
      assert {:ok, %{escalated: true}} = update(ctx, :escalate, ctx.staff, approved)
    end

    test "a nested action declared for a person is refused when the context is handed on", ctx do
      input = %{id: ctx.ticket.id}

      assert {:error, %Ash.Error.Forbidden{}} =
               Ticket
               |> Ash.ActionInput.for_action(:close_all, input,
                 actor: ctx.staff,
                 tenant: ctx.site.id,
                 context: %{shared: @hub}
               )
               |> Ash.run_action()

      assert {:ok, 1} =
               Ticket
               |> Ash.ActionInput.for_action(:close_all, input,
                 actor: ctx.staff,
                 tenant: ctx.site.id
               )
               |> Ash.run_action()
    end
  end

  describe "the hub reads the same rule" do
    test "Info gives each action's rule, and the hub's rule has source :ash" do
      assert %{cap: :person, line: "Close a ticket"} = AgentRules.Info.rule(Ticket, :close)
      assert AgentRules.Info.rule(Ticket, :read) == nil

      assert [%{tool: "hub_desk:ticket:wipe", cap: :never, source: :ash}] =
               AgentRules.Info.hub_rules(Ticket, :wipe, "hub_desk:ticket:wipe")
    end

    test "the catalogue lists only what the Ash rules leave, and the door answers the line",
         ctx do
      listed = ctx |> caller() |> Catalog.for("all") |> Enum.map(& &1.name)

      assert "hub_desk:ticket:read" in listed
      assert "hub_desk:ticket:escalate" in listed
      refute "hub_desk:ticket:close" in listed
      refute "hub_desk:ticket:wipe" in listed

      assert {:refused, {:person, line}} =
               Call.run(caller(ctx), "hub_desk:ticket:close", %{"id" => ctx.ticket.id})

      assert line =~ "Close a ticket"

      assert {:refused, {:never, never}} =
               Call.run(caller(ctx), "hub_desk:ticket:wipe", %{"id" => ctx.ticket.id})

      assert never =~ "The tool's own action says Never for hub_desk:ticket:wipe"

      assert {:asked, _card} =
               Call.run(caller(ctx), "hub_desk:ticket:escalate", %{"id" => ctx.ticket.id})
    end

    test "the hub card's Only a person lines come from the declared rules", ctx do
      lines = Rules.person_lines(ctx.site.id)

      for line <- [
            "Close a ticket",
            "Publish a version of a workflow",
            "Answer a decision card",
            "Raise a level or a budget",
            "Let a tool run alone"
          ],
          do: assert(line in lines)
    end

    test "the hub's context cannot be forged through a call's arguments", ctx do
      forged = %{
        "id" => ctx.ticket.id,
        "context" => %{"shared" => %{"hub" => %{"approved" => true}}},
        "approved" => true
      }

      assert {:refused, {:invalid, sentence, _table}} =
               Call.run(caller(ctx), "hub_desk:ticket:escalate", forged)

      assert sentence =~ "approved, context"

      assert {:refused, {:invalid, beside, _table}} =
               Call.run(caller(ctx), "hub_desk:ticket:escalate", Map.put(forged, "input", %{}))

      assert beside =~ "approved, context was sent beside input"

      assert {:asked, _card} =
               Call.run(caller(ctx), "hub_desk:ticket:escalate", %{
                 "id" => ctx.ticket.id,
                 "input" => %{}
               })

      assert %{escalated: false} =
               Ash.get!(Ticket, ctx.ticket.id, tenant: ctx.site.id, authorize?: false)
    end
  end

  test "every line a resource declares is marked for the catalogue, so mix gettext.extract finds it" do
    lines =
      for path <- Path.wildcard("lib/**/*.ex"),
          {:agent_rules, _meta, [[do: block]]} <- path |> File.read!() |> blocks(),
          {:rule, _rule, [_actions, _cap, options]} <- List.wrap(unblock(block)),
          {:line, line} <- options,
          do: {path, line}

    assert length(lines) >= 7

    for {path, line} <- lines,
        do: assert(match?({:gettext_noop, _meta, [text]} when is_binary(text), line), path)
  end

  defp blocks(source) do
    {_quoted, found} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:agent_rules, _meta, [[do: _block]]} = node, found -> {node, [node | found]}
        node, found -> {node, found}
      end)

    found
  end

  defp unblock({:__block__, _meta, rules}), do: rules
  defp unblock(rule), do: rule

  test "the verifier refuses a rule no policy of the resource covers" do
    source = """
    defmodule MishkaAutomation.Hub.AgentRulesTest.Uncovered do
      use Ash.Resource,
        domain: nil,
        validate_domain_inclusion?: false,
        data_layer: Ash.DataLayer.Ets,
        authorizers: [Ash.Policy.Authorizer],
        extensions: [MishkaAutomation.Hub.AgentRules]

      actions do
        defaults [:read]
        update :close
      end

      agent_rules do
        rule :close, :person, line: "Close it"
      end

      policies do
        policy action(:read) do
          authorize_if always()
        end
      end

      attributes do
        uuid_primary_key :id
      end
    end
    """

    told = ExUnit.CaptureIO.capture_io(:stderr, fn -> Code.compile_string(source) end)
    assert told =~ "no policy of MishkaAutomation.Hub.AgentRulesTest.Uncovered covers :close"

    # Spark tells a verifier's error as a compile warning, which `--warnings-as-errors` stops;
    # the module itself still holds the rule it was given.
    assert %{cap: :person} =
             AgentRules.Info.rule(MishkaAutomation.Hub.AgentRulesTest.Uncovered, :close)
  end
end
