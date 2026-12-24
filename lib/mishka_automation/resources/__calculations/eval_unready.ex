# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.EvalUnready do
  @moduledoc """
  What the examples of a `MishkaAutomation.EvalSuite` wait for (`unready`, #329): nil when they can
  be checked; `%{why: "no model"}` in the words of its subject
  (`MishkaAutomation.Evals.Subject`, `unready/1`), with `rests?: true` while its workflow is archived,
  or `%{gone?: true}` when what it tests is not installed. The subject is asked once for all of its suites, whatever sites they are of.
  """

  use Ash.Resource.Calculation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins

  @impl true
  def load(_query, _opts, _context), do: [:subject, :site_id, :rests?]

  @impl true
  def calculate(suites, _opts, _context) do
    waiting =
      suites
      |> Enum.group_by(& &1.subject, & &1.site_id)
      |> Map.new(fn {subject, site_ids} -> {subject, of(subject, Enum.uniq(site_ids))} end)

    Enum.map(suites, &said(waiting[&1.subject], &1))
  end

  defp of(subject, site_ids) do
    case Plugins.fetch(:eval_subjects, subject) do
      :error ->
        :gone

      {:ok, module} ->
        if function_exported?(module, :unready, 1), do: module.unready(site_ids), else: %{}
    end
  end

  defp said(:gone, _suite), do: %{gone?: true, why: nil}

  defp said(_waiting, %{rests?: true}),
    do: %{gone?: false, rests?: true, why: gettext("its workflow is archived")}

  defp said(waiting, %{site_id: site_id}) do
    case waiting do
      %{^site_id => why} -> %{gone?: false, why: why}
      _ready -> nil
    end
  end
end
