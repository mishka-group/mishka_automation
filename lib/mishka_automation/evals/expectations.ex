# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Expectations do
  @moduledoc """
  Whether an example can be run and judged (#328): its input as its suite's subject checks it
  (`MishkaAutomation.Evals.Subject`, `input/2`), and each check it expects installed, with options
  that check builds. The one door of every example, a person's
  (`MishkaAutomation.Resources.Changes.EvalCaseFits`) and a source's
  (`MishkaAutomation.Evals.Shipped`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.{Example, Grader, Judged}
  alias MishkaAutomation.Plugins

  @doc """
  The `input` and the `expect` (`MishkaAutomation.Evals.Example.Expected`) of an example of a suite
  of `subject` on `site_id`, as they are kept, or `{:error, field, sentence}`.
  """
  @spec fit(String.t(), map(), [Example.Expected.t()], String.t()) ::
          {:ok, %{input: map(), expect: [Example.Expected.t()]}}
          | {:error, :input | :expect, String.t()}
  def fit(subject, input, expect, site_id) do
    with {:ok, input} <- input(subject, input, site_id),
         :ok <- checked(expect) do
      {:ok, %{input: input, expect: expect}}
    end
  end

  defp input(key, input, site_id) do
    with {:ok, subject} <- Plugins.fetch(:eval_subjects, key),
         {:ok, input} <- taken(subject, input, site_id) do
      {:ok, input}
    else
      {:error, sentence} -> {:error, :input, sentence}
      :error -> {:error, :input, gettext("What this suite tests is not installed now.")}
    end
  end

  defp taken(subject, input, site_id) do
    case function_exported?(subject, :input, 2) do
      true -> subject.input(input, %{site_id: site_id})
      false -> {:ok, input}
    end
  end

  @doc "Whether each check of `expect` is installed and reads its options, or `{:error, :expect, sentence}`."
  @spec checked([Example.Expected.t()]) :: :ok | {:error, :expect, String.t()}
  def checked([]), do: {:error, :expect, gettext("Say what a good answer has.")}

  def checked(expect) do
    if Enum.count(expect, &(&1.check == Judged.check())) > Judged.most(),
      do: {:error, :expect, Judged.too_many()},
      else: each(expect)
  end

  defp each(expect) do
    Enum.reduce_while(expect, :ok, fn expected, :ok ->
      with {:ok, grader} <- Plugins.fetch(:checks, expected.check),
           {:ok, _options} <- Grader.options(grader, expected.options) do
        {:cont, :ok}
      else
        :error ->
          {:halt,
           {:error, :expect,
            gettext("The check \"{$check}\" is not installed now.", check: expected.check)}}

        {:error, _errors} ->
          {:halt,
           {:error, :expect,
            gettext("The check \"{$check}\" cannot read these options.", check: expected.check)}}
      end
    end)
  end
end
