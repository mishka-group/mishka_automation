# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Value do
  @moduledoc """
  The rule "A value" (`rule.value`): the value at `path` compares with `value` by `op`, as a rule of a
  Choose a path step does (`MishkaAutomation.StepType.Condition.holds?/3`).
  """

  use MishkaAutomation.Evals.Grader,
    key: "rule.value",
    label: "A value",
    summary: "One value of the result compares with the one you give.",
    runs_on: [:example, :step],
    settings: MishkaAutomation.Evals.Check.Value.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.StepType.Condition

  @impl true
  def grade(%{data: data}, %{path: path, op: op, value: value} = options, _context) do
    case Read.value(data, path) do
      {:ok, found} ->
        said = Read.short(found)

        opts = [evidence: %{path: path, found: said, op: op, value: value}]

        case Condition.holds?(found, op, value) do
          true ->
            Verdict.pass(
              gettext("{$name} is \"{$found}\".", name: Read.name(path), found: said),
              opts
            )

          false ->
            Verdict.fail(
              gettext("{$name} is \"{$found}\". {$rule}",
                name: Read.name(path),
                found: said,
                rule: expects(options)
              ),
              opts
            )
        end

      {:none, missing} ->
        if op == "empty" and is_nil(data["failed"]) and is_map(parent(data, path)),
          do: Verdict.pass(gettext("{$name} is empty.", name: Read.name(path))),
          else: missing
    end
  end

  # An empty value passes "is empty" only when what holds it was reached.
  defp parent(data, path) do
    case path |> String.split(".") |> Enum.drop(-1) do
      [] -> data
      above -> Condition.read(data, Enum.join(above, "."))
    end
  end

  @impl true
  def short(%{evidence: %{"found" => found}, status: :fail}) when is_binary(found),
    do: String.slice(found, 0, 24)

  def short(_verdict), do: nil

  @impl true
  def expects(%{path: path, op: op, value: value}) do
    words = Enum.find_value(Condition.operators(), op, fn {words, key} -> key == op && words end)
    compares = Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", words)

    case Condition.valued?(op) do
      true ->
        gettext("{$name} {$compares} \"{$value}\".",
          name: Read.name(path),
          compares: compares,
          value: Read.short(value || "")
        )

      false ->
        gettext("{$name} {$compares}.", name: Read.name(path), compares: compares)
    end
  end
end

defmodule MishkaAutomation.Evals.Check.Value.Options do
  @moduledoc "The options of `MishkaAutomation.Evals.Check.Value`: the `path`, the operator `op` and the `value`."
  use GuardedStruct

  guardedstruct do
    field :path, String.t(),
      enforce: true,
      derives:
        "sanitize(trim) validate(string, max_len=200, regex=^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)*$)"

    field :op, String.t(),
      default: "eq",
      derives:
        "validate(enum=String[eq::neq::gt::gte::lt::lte::contains::one_of::empty::not_empty])"

    field :value, any()
  end
end
