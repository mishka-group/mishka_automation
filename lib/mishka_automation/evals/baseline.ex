# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Baseline do
  @moduledoc """
  Whether shipped examples can tell good work from none (#335). Each brings a `reference`, a good outcome
  as its author wrote it, which must pass every check; and the outcome of a part that does nothing must not
  pass, unless the example says that nothing should happen (`quiet`). An example that fails either says
  nothing when it is green, so a suite that holds one is shown as broken.

  Pure: no model is asked and nothing is read, so it runs before each run and in an extension's own test
  (`MishkaAutomation.Test.Evals.assert_baselines/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.{Example, Grader}
  alias MishkaAutomation.Plugins

  @nothing %{"ended" => "succeeded", "steps" => %{}}

  @doc "The outcome of a workflow that did nothing."
  @spec nothing() :: map()
  def nothing, do: @nothing

  @doc """
  What is wrong with `example`, or nil: `:no_reference`, `{:reference, check}` for the first check its
  reference does not pass, or `:nothing_passes`.
  """
  @spec wrong(Example.t(), map()) ::
          nil | :no_reference | :nothing_passes | {:reference, String.t()}
  def wrong(example, context \\ %{})
  def wrong(%{reference: nil}, _context), do: :no_reference

  def wrong(example, context) do
    failed = Enum.find(example.expect, &(not passes?(&1, example.reference, example, context)))

    cond do
      failed -> {:reference, failed.check}
      example.quiet -> nil
      Enum.all?(example.expect, &passes?(&1, @nothing, example, context)) -> :nothing_passes
      true -> nil
    end
  end

  defp passes?(expected, data, example, context) do
    with {:ok, grader} <- Plugins.fetch(:checks, expected.check),
         {:ok, options} <- Grader.options(grader, expected.options) do
      context = Map.merge(%{example: example, try: 1}, context)
      match?(%{status: :pass}, Map.new(grader.grade(%{data: data}, options, context)))
    else
      _not_there -> false
    end
  end

  @doc "The sentence that says a suite with one of `examples` is broken, or nil when each is proven."
  @spec broken([Example.t()], map()) :: String.t() | nil
  def broken(examples, context \\ %{}) do
    Enum.find_value(examples, fn example ->
      case wrong(example, context) do
        nil -> nil
        why -> said(why, example.name)
      end
    end)
  end

  defp said(:no_reference, name),
    do:
      plain("default", gettext_noop("Broken: \"{$name}\" ships no good answer to prove it with."),
        name: name
      )

  defp said({:reference, check}, name),
    do:
      plain(
        "default",
        gettext_noop("Broken: the good answer of \"{$name}\" does not pass {$check}."),
        name: name,
        check: check
      )

  defp said(:nothing_passes, name),
    do:
      plain("default", gettext_noop("Broken: \"{$name}\" would pass with nothing done."),
        name: name
      )
end
