# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.GroupSetup do
  @moduledoc """
  How a group runs and its rules for the whole group (#33's Group tab, `GROUP-SETTINGS.md`):
  its mode, the list a for-each group goes through or how many times it runs (`times`), the group it sits inside, what a failed step does, when a together or for-each group is done, retrying the
  group and what then, how many run at once, how long a list may be and how long the group may
  take, its own level ("Level for this group": the workflow's or lower, never above it, which
  its steps' level gate takes, `MishkaAutomation.Workflow.Draft`), its own budget ("Budget for the
  group": the most its steps may cost in one run, `MishkaAutomation.Spend.GroupCap`), who does the
  work of the steps that do not say so ("Runs on", `MishkaAutomation.Workflow.RunsOn`), and a free note the canvas shows on the group (at most 200 characters, kept in the draft's
  group `note`). Saved as you type (`MishkaAutomation.Builder.Typed`).

  A field shows only in the modes that use it, as `Typed` keeps only those rules: "How many must
  succeed" needs a together or for-each group whose Done when takes a count (a join rule with
  `counted: true`, such as "A number of them" or "Enough approvals"), so a join left in the form by
  an in-order group never shows it. "Done when this expression is true" shows only for the
  `script` join rule (`MishkaAutomation.JoinRule.Script`) and is kept as the rule's
  `join_options.expression`, with "Written in" (`join_options.language`) only when more than one
  script language is offered (`MishkaAutomation.Builder.Typed.languages?/1`); else it is Lua. For a
  person without the script permission the expression is read-only and Done when offers no
  expression (`join_choices/1`).

  Every choice comes from the group-rule plugins (`MishkaAutomation.Plugins.infos/1`): the core's
  and whatever another extension adds, never a fixed list. An empty rule takes the workflow's or
  the app's value (`MishkaAutomation.Workflow.GroupRules.resolve/3`).

  The form is drawn in the Inspector rail: the choices with long words (how its steps run, what a
  failed step does, Done when with its count and its Lua expression) take the rail's whole width,
  and the short numbers share a line two by two.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{GroupSetup, Typed}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Workflow.RunsOn
  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :group_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      groups do
        group :how do
          fields [:mode, :items, :times, :parent, :on_failure]
        end

        group :done do
          fields [:join, :count, :language, :join_expression]
        end

        group :rules do
          fields [
            :retry_times,
            :retry_then,
            :max_parallel,
            :max_items,
            :time_limit_seconds
          ]

          ui do
            columns 2
          end
        end

        group :about do
          fields [:level, :budget, :runs_on, :machine, :note]
        end
      end

      fields do
        field :mode, :select do
          options fn -> GroupSetup.choices(:group_modes) end

          ui do
            label fn -> dgettext("mishka_gervaz", "How its steps run") end
          end
        end

        field :items, :text do
          visible fn state -> FormState.value(state, :mode, "in_order") == "for_each" end

          ui do
            label fn -> dgettext("mishka_gervaz", "The list it goes through") end
            placeholder fn -> "steps.fetch.output.items" end
          end
        end

        field :times, :number do
          visible fn state -> FormState.value(state, :mode, "in_order") == "for_each" end

          ui do
            label fn -> dgettext("mishka_gervaz", "How many times") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Or, with no list: run this many times, each run on its own. Each reads item (1 up to the count) and index (0 up); the next group reads every answer at steps.<group>__join.output. At most the group's items limit."
              )
            end
          end
        end

        field :parent, :select do
          options fn state -> state.defaults[:parents] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Inside group") end
            placeholder fn -> dgettext("mishka_gervaz", "None: on the canvas") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A group inside another runs as one step of it. It has no pipes; its result goes back to its parent."
              )
            end
          end
        end

        field :on_failure, :select do
          options &GroupSetup.defaulted_choices(&1, :failure_rules)
          default ""

          ui do
            label fn -> dgettext("mishka_gervaz", "If a step fails") end
          end
        end

        field :join, :select do
          options &GroupSetup.join_choices/1
          visible fn state -> FormState.value(state, :mode, "in_order") != "in_order" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Done when") end
            description &GroupSetup.join_words/1
          end
        end

        field :count, :number do
          visible fn state ->
            FormState.value(state, :mode, "in_order") != "in_order" and
              GroupSetup.counted?(FormState.value(state, :join, "all"))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "How many must succeed") end
          end
        end

        field :language, :select do
          readonly &Typed.lua_read_only?/1
          options &Typed.languages/1

          visible fn state ->
            FormState.value(state, :mode, "in_order") != "in_order" and
              FormState.value(state, :join, "all") == "script" and Typed.languages?(state)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Written in") end
          end
        end

        field :join_expression, :textarea do
          readonly &Typed.lua_read_only?/1

          visible fn state ->
            FormState.value(state, :mode, "in_order") != "in_order" and
              FormState.value(state, :join, "all") == "script"
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Done when this expression is true") end
            rows 3
            extra &Typed.code_box(&1, :expression)

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It reads total, needed, ok, refused, failed and open; ok counts the refused ones too, so ok - refused is the ones that succeeded. For example: ok - refused >= 2 and failed == 0. Writing it needs the script permission."
              )
            end
          end
        end

        field :retry_times, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Retry the group") end
            description fn -> dgettext("mishka_gervaz", "Times, after it failed.") end
          end
        end

        field :retry_then, :select do
          options &GroupSetup.defaulted_choices(&1, :fallbacks)
          default ""

          ui do
            label fn -> dgettext("mishka_gervaz", "Then") end
          end
        end

        field :max_parallel, :number do
          visible fn state -> FormState.value(state, :mode, "in_order") != "in_order" end

          ui do
            label fn -> dgettext("mishka_gervaz", "At most at once") end
          end
        end

        field :max_items, :number do
          visible fn state -> FormState.value(state, :mode, "in_order") == "for_each" end

          ui do
            label fn -> dgettext("mishka_gervaz", "At most items") end
          end
        end

        field :time_limit_seconds, :number do
          visible fn state -> FormState.value(state, :mode, "in_order") != "in_order" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Time limit") end

            description fn ->
              dgettext("mishka_gervaz", "Seconds, waits included; 0 is no limit.")
            end
          end
        end

        field :level, :select do
          default ""
          options &GroupSetup.levels/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Level for this group") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its steps wait for a person as this level says. It can be stricter than the workflow's level, never looser."
              )
            end
          end
        end

        field :budget, :number do
          live_errors true
          min 0
          max 1_000_000

          ui do
            label fn -> dgettext("mishka_gervaz", "Budget for the group") end
            suffix fn -> dgettext("mishka_gervaz", "USD a run") end
            step 0.01

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One run may spend this much at most on the steps in here. Empty is no limit, 0 lets nothing that costs run. The workflow's own budget still counts everything."
              )
            end
          end
        end

        field :runs_on, :select do
          options &GroupSetup.runs_on_choices/1
          default ""

          ui do
            label fn -> dgettext("mishka_gervaz", "Runs on") end
            description &GroupSetup.runs_on_words/1
          end
        end

        field :machine, :relation do
          resource MishkaAutomation.CodingMachine
          visible fn state -> FormState.value(state, :runs_on, "") == "machine" end
          display_field &Choices.machine_and_agent/2
          search_field :name
          mode :search
          load_action :pick
          load &Choices.step_machines/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Machine") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a machine") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No machine that takes work of this project matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only a machine whose page lets this workflow's project send it work is offered. What a machine has already stays there when you change this."
              )
            end
          end
        end

        field :note, :textarea do
          ui do
            label fn -> dgettext("mishka_gervaz", "Note") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Checks fail: redo the draft, at most 2 times")
            end

            rows 2

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Shown on the group in the canvas. At most 200 characters."
              )
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc "The choices of one kind of group rule, `{label, key}`, from its plugins."
  @spec choices(Plugins.kind()) :: [{String.t(), String.t()}]
  def choices(kind), do: Enum.map(Plugins.infos(kind), &{&1.label, &1.key})

  @doc """
  Done when's choices, `{label, key}`. A person who may not write Lua
  (`MishkaAutomation.Builder.Typed.lua_read_only?/1`) is not offered "An expression"
  (`MishkaAutomation.JoinRule.Script`), unless the group already ends by one, so the form still
  shows what the group holds.
  """
  @spec join_choices(map()) :: [{String.t(), String.t()}]
  def join_choices(state) do
    script = Plugins.key(MishkaAutomation.JoinRule.Script)

    case Typed.lua_read_only?(state) and state.defaults[:join] != script do
      true -> Enum.reject(choices(:join_rules), &(elem(&1, 1) == script))
      false -> choices(:join_rules)
    end
  end

  @doc """
  The choices of "If a step fails" (`:failure_rules`) or retry "Then" (`:fallbacks`), led by the
  empty one, which names what the group takes while nothing is chosen, as Level's "Same as the
  workflow" does: the value the run uses (`MishkaAutomation.Workflow.GroupRules.resolve/3`, kept
  as `defaults.inherited`), by its plugin's label.
  """
  @spec defaulted_choices(map(), :failure_rules | :fallbacks) :: [{String.t(), String.t()}]
  def defaulted_choices(state, kind) do
    empty =
      case inherited_label(kind, (state.defaults[:inherited] || %{})[kind]) do
        nil -> dgettext("mishka_gervaz", "The workflow's default")
        label -> dgettext("mishka_gervaz", "The workflow's default ({$label})", label: label)
      end

    [{empty, ""} | choices(kind)]
  end

  defp inherited_label(kind, key) when is_binary(key) do
    case Plugins.fetch(kind, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  defp inherited_label(_kind, _key), do: nil

  @doc "Done when's note, which tells a person who may not write Lua why it offers none."
  @spec join_words(map()) :: String.t()
  def join_words(state) do
    words =
      dgettext(
        "mishka_gervaz",
        "When the group counts as done: once every branch has finished (a refused one too), once a number of them succeeded (1 is any one; a refused one never counts), or once a number of them were approved (too many refused fails the group)."
      )

    case Typed.lua_read_only?(state) do
      true ->
        words <>
          " " <>
          dgettext(
            "mishka_gervaz",
            "An expression needs the script permission (admin:dashboard:automation:script)."
          )

      false ->
        words
    end
  end

  @doc """
  "Level for this group"'s choices: the workflow's own (empty, "Same as the workflow (2)") and every
  level from 1 up to the workflow's (`workflow_level` in the form's `defaults`), never above it.
  """
  @spec levels(map()) :: [{String.t(), String.t()}]
  def levels(state) do
    top = state.defaults[:workflow_level] || 4

    same =
      {dgettext("mishka_gervaz", "Same as the workflow ({$level})", level: top), ""}

    [same | Enum.map(1..top//1, &{dgettext("mishka_gervaz", "Level {$n}", n: &1), to_string(&1)})]
  end

  @doc """
  The choices of "Runs on". The empty one names what the steps take while the group says nothing: a group
  around this one, or the site's own server, which a group inside another may then choose itself.
  """
  @spec runs_on_choices(map()) :: [{String.t(), String.t()}]
  def runs_on_choices(state) do
    server = dgettext("mishka_gervaz", "The server")

    unsaid =
      case state.defaults[:around] do
        nil ->
          [{server, ""}]

        {_who, group} ->
          [
            {dgettext("mishka_gervaz", "As the group \"{$group}\"", group: group), ""},
            {server, RunsOn.model()}
          ]
      end

    unsaid ++
      [
        {dgettext("mishka_gervaz", "Server agent"), RunsOn.server()},
        {dgettext("mishka_gervaz", "One machine"), "machine"}
      ]
  end

  @doc """
  What stands under "Runs on": what the choice does. That a machine or the server agent does not take the work now
  is the Audit's to say, which reads it once.
  """
  @spec runs_on_words(map()) :: String.t()
  def runs_on_words(state) do
    case {FormState.value(state, :runs_on, ""), state.defaults[:around]} do
      {"server", _around} ->
        dgettext(
          "mishka_gervaz",
          "A coding agent on the server does each AI step in here that does not say itself who does its work."
        )

      {"machine", _around} ->
        dgettext(
          "mishka_gervaz",
          "This machine does each AI step and Coding agent step in here that does not say itself where it runs."
        )

      {who, around} when who == "api" or is_nil(around) ->
        dgettext(
          "mishka_gervaz",
          "The AI steps in here ask a model of the site, unless a step says otherwise."
        )

      {_nobody, {_who, group}} ->
        dgettext(
          "mishka_gervaz",
          "The steps in here run where the group \"{$group}\" says, unless a step says otherwise.",
          group: group
        )
    end
  end

  @doc "The choice of \"Runs on\" a group's `runs_on` stands for."
  @spec who(String.t() | nil) :: String.t()
  def who(nil), do: ""
  def who(runs_on), do: if(said?(runs_on), do: runs_on, else: "machine")

  # What a group says without naming a machine.
  defp said?(runs_on), do: runs_on in [RunsOn.server(), RunsOn.model()]

  @doc "The machine a group's `runs_on` names, or nil."
  @spec machine(String.t() | nil) :: String.t() | nil
  def machine(runs_on), do: if(who(runs_on) == "machine", do: runs_on)

  @doc "The `runs_on` the choice `who` and the picked `machine` make; nil while no machine is picked."
  @spec runs_on(String.t() | nil, term()) :: String.t() | nil
  def runs_on("machine", machine), do: Choices.picked(machine)
  def runs_on(who, _machine), do: if(said?(who), do: who)

  @doc "The fields read from the form's state, as the browser does not send them."
  @spec picks() :: [atom()]
  def picks, do: [:machine]

  @doc "Whether the join rule `key` takes the group's count (\"How many must succeed\")."
  @spec counted?(String.t() | nil) :: boolean()
  def counted?(key) do
    case Plugins.fetch(:join_rules, key) do
      {:ok, module} -> Plugins.values(module).counted
      :error -> false
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [
        :mode,
        :items,
        :times,
        :parent,
        :on_failure,
        :join,
        :count,
        :join_expression,
        :language,
        :retry_times,
        :retry_then,
        :max_parallel,
        :max_items,
        :time_limit_seconds,
        :level,
        :budget,
        :runs_on,
        :machine,
        :note
      ]

      validate attribute_in(:runs_on, ["server", "machine"]),
        where: [present(:runs_on)],
        message:
          dgettext_noop(
            "mishka_gervaz",
            "This is server, or machine with one picked in machine, or empty."
          )

      validate present(:machine),
        where: [attribute_equals(:runs_on, "machine")],
        message: dgettext_noop("mishka_gervaz", "Pick a machine.")

      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :mode, :string, public?: true
    attribute :items, :string, public?: true
    attribute :times, :integer, public?: true
    attribute :parent, :string, public?: true
    attribute :on_failure, :string, public?: true
    attribute :join, :string, public?: true
    attribute :count, :integer, public?: true

    attribute :join_expression, :string,
      public?: true,
      constraints: [trim?: false, allow_empty?: true]

    attribute :language, :string, public?: true
    attribute :retry_times, :integer, public?: true
    attribute :retry_then, :string, public?: true
    attribute :max_parallel, :integer, public?: true
    attribute :max_items, :integer, public?: true
    attribute :time_limit_seconds, :integer, public?: true
    attribute :level, :integer, public?: true, constraints: [min: 1, max: 4]
    attribute :budget, :decimal, public?: true, constraints: [min: 0, max: 1_000_000]
    attribute :runs_on, :string, public?: true
    attribute :machine, :string, public?: true
    attribute :note, :string, public?: true, constraints: [max_length: 200]
  end
end
