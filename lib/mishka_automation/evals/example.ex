# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Example do
  @moduledoc """
  One example of a suite as a subject and a grader see it, and as a source offers it (#328): its
  `name`, the `input` the subject is handed (its keys text), what a good answer has (`expect`, a
  list of `MishkaAutomation.Evals.Example.Expected`), and whether it is `held` back.
  """

  use GuardedStruct

  alias MishkaAutomation.Evals.Example.Expected

  guardedstruct do
    field :id, String.t()

    field :name, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    dynamic_field :input

    field :expect, list(struct()),
      enforce: true,
      derives: "validate(list, not_empty)",
      structs: Expected

    field :held, boolean(), default: false, derives: "validate(boolean)"

    dynamic_field :reference,
      doc:
        "A shipped example's own good outcome, its keys text, which must pass every check (`MishkaAutomation.Evals.Baseline`)."

    field :quiet, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether the right answer is that nothing happens, so doing nothing may pass."

    field :kept, map(),
      default: %{},
      derives: "validate(map)",
      doc:
        "What its subject had it keep of a try before (`c:MishkaAutomation.Evals.Subject.outcome/2`)."

    dynamic_field :asked,
      doc:
        "Which try this is, set as it is asked: the `run_id`, the `try` from 1 and how many `tries` the run gives it. An outcome that comes later (`c:MishkaAutomation.Evals.Subject.outcome/2`) finds its work again by it."
  end

  @doc "The example of a row of `MishkaAutomation.EvalCase`."
  @spec of(struct()) :: t()
  def of(kase) do
    struct(__MODULE__,
      id: kase.id,
      name: kase.name,
      input: kase.input,
      expect: Enum.map(kase.expect, &Expected.load/1),
      held: kase.held,
      kept: kase.kept
    )
  end
end

defmodule MishkaAutomation.Evals.Example.Expected do
  @moduledoc """
  One thing a good answer has: the `check` that reads it (the key of a
  `MishkaAutomation.Evals.Grader`), that check's `options`, and whether it `must` pass.
  """

  use GuardedStruct

  guardedstruct do
    field :check, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"
    dynamic_field :options
    field :must, boolean(), default: false, derives: "validate(boolean)"
  end

  @doc "It as an example's row keeps it: a map with text keys."
  @spec dump(t()) :: map()
  def dump(%{check: check, options: options, must: must}),
    do: %{
      "check" => check,
      "options" => options |> JSON.encode!() |> JSON.decode!(),
      "must" => must
    }

  @doc "What an example's row keeps; one that names no check is kept as the check `\"\"`."
  @spec load(map()) :: t()
  def load(kept),
    do:
      struct(__MODULE__,
        check: to_string(kept["check"]),
        options: kept["options"] || %{},
        must: kept["must"] == true
      )
end
