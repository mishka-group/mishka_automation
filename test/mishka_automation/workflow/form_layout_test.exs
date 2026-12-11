# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.FormLayoutTest do
  @moduledoc """
  The layout a form declares: "Its memory limits" (`MishkaAutomation.Workflow.Page.MemoryLimitsForm`)
  lays its limits in two columns like the other Settings forms, and no field of any Automation
  form spans more columns than the grid it is drawn in, which would make the browser add an
  implicit column and squeeze the fields beside it.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.Page.MemoryLimitsForm
  alias MishkaGervaz.Resource.Info.Form

  test "its memory limits sit in one two-column group, the choice and the toggle across it" do
    assert [%{name: :limits, fields: fields} = group] = Form.groups(MemoryLimitsForm)
    assert columns(group) == 2
    assert fields == [:on_full, :keep_failures, :sample_every, :keep_failure_input]

    spans = Map.new(Form.fields(MemoryLimitsForm), &{&1.name, span(&1)})

    assert %{on_full: 2, keep_failures: 1, sample_every: 1, keep_failure_input: 2} =
             Map.take(spans, fields)

    ungrouped = for field <- Form.fields(MemoryLimitsForm), field.name not in fields, do: field
    assert [%{name: :workflow_id, type: :hidden}] = ungrouped
  end

  test "no field of an Automation form spans more columns than its grid has" do
    wider =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          Form.fields(resource) != [],
          grids = grids(resource),
          field <- Form.fields(resource),
          span(field) > Map.get(grids, field.name, layout_columns(resource)),
          do: {resource, field.name}

    assert wider == []
  end

  defp grids(resource) do
    for group <- Form.groups(resource), name <- group.fields, into: %{} do
      {name, columns(group) || layout_columns(resource)}
    end
  end

  defp layout_columns(resource) do
    case Form.config(resource) do
      %{layout: %{columns: columns}} when is_integer(columns) -> columns
      _one -> 1
    end
  end

  defp columns(%{ui: %{columns: columns}}), do: columns
  defp columns(_group), do: nil

  defp span(%{ui: %{span: span}}) when is_integer(span), do: span
  defp span(_field), do: 1
end
