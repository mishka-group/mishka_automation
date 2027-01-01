# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Join do
  @moduledoc """
  Waits for the steps a `MishkaAutomation.StepType.FanOut` or a
  `MishkaAutomation.StepType.ForEach` started, then goes on as `ok`. A group whose steps run
  together or for each item ends in one (`MishkaAutomation.Workflow.Draft.compile/1`), with the
  group's rules as its settings: when it is done (`join`, `count`), what a failed branch does
  (`on_failure`), how many branches run at once, how many items a list may have, and the group's
  time limit.
  """

  use MishkaAutomation.StepType,
    key: "join",
    label: "Join",
    summary: "Waits for the steps before it, then goes on.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Join.Settings

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "merge, collect, wait for all, bring together"

  defmodule Settings do
    @moduledoc """
    A join's rules, written by \`MishkaAutomation.Workflow.Draft.compile/1\` from its group's
    rules with every empty one filled (\`MishkaAutomation.Workflow.GroupRules\`); the gate copies
    them when it opens. `join` and `on_failure` name an installed join rule and failure rule
    (`MishkaAutomation.Plugins`).
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :join, String.t(),
        default: "all",
        derives: "sanitize(trim) validate(string, max_len=80)"

      field :on_failure, String.t(),
        default: "fail",
        derives: "sanitize(trim) validate(string, max_len=80)"

      field :count, integer(), derives: "validate(optional=[integer, min_len=1, max_len=100000])"

      field :max_parallel, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=1000])"

      field :max_items, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=1000000])"

      field :time_limit_seconds, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=2592000])"

      field :lane, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=20])"
      field :retry, map(), default: %{}
      field :join_options, map(), default: %{}
      field :failure_options, map(), default: %{}
    end

    @doc false
    def check(attrs) do
      join = Map.get(attrs, :join, "all")
      on_failure = Map.get(attrs, :on_failure, "fail")

      with :ok <- rule(:join_rules, :join, join, gettext("Choose when the join is done.")),
           :ok <-
             rule(
               :failure_rules,
               :on_failure,
               on_failure,
               gettext("Choose what a failed branch does.")
             ) do
        {:ok, attrs}
      end
    end

    defp rule(kind, field, key, message) do
      case MishkaAutomation.Plugins.fetch(kind, key) do
        {:ok, _module} -> :ok
        :error -> {:error, %{field: field, action: :rule, message: message}}
      end
    end
  end

  @doc """
  The Builder's Setup of a join: the rules as the group rail offers them, and its numbers. The
  maps the compiler fills (`retry`, `join_options`, `failure_options`) and the lane are not set
  by hand.
  """
  @impl MishkaAutomation.StepType
  def setup_keys(_context) do
    [
      [name: :join, type: :select, options: choices(:join_rules), label: gettext("Done when")],
      [name: :count, type: :number, label: gettext("How many must succeed")],
      [
        name: :on_failure,
        type: :select,
        options: choices(:failure_rules),
        label: gettext("If a branch fails")
      ],
      [name: :max_parallel, type: :number, label: gettext("At most at once")],
      [name: :max_items, type: :number, label: gettext("At most this many items")],
      [name: :time_limit_seconds, type: :number, label: gettext("Time limit (seconds)")]
    ]
  end

  defp choices(kind),
    do: Enum.map(MishkaAutomation.Plugins.infos(kind), &{&1.label, &1.key})

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end
