# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.FromTemplate do
  @moduledoc """
  The examples the template of a workflow ships (`c:MishkaAutomation.Template.examples/0`, #331), so a
  new site checks the workflow before it ran once.

  They come along once, as the workflow's suite is made (`MishkaAutomation.Evals.Provide`), or when a
  person takes them into a suite that has no example (`bring/2`). From then on they are the site's own:
  a person changes and removes them like those they wrote. One whose steps the workflow no longer has is
  left out.
  """

  alias MishkaAutomation.{EvalCase, Plugins}
  alias MishkaAutomation.Evals.{Example, Expectations}
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Workflow.Readable

  @source "workflow.template"

  @doc "The `source` of an example that came with a template."
  @spec source() :: String.t()
  def source, do: @source

  @doc "The examples the template of `workflow` ships that fit its steps. No query."
  @spec of(struct() | nil) :: [Example.t()]
  def of(%{template_key: key, draft: _draft} = workflow) when is_binary(key) do
    steps = MapSet.new(Readable.of(workflow)["steps"] || [], & &1["id"])

    with {:ok, template} <- Plugins.fetch(:templates, key),
         true <- function_exported?(template, :examples, 0) do
      for shape <- template.examples(),
          {:ok, example} <- [Example.builder(shape)],
          fits?(example, steps),
          do: example
    else
      _none -> []
    end
  end

  def of(_workflow), do: []

  # An example whose steps a person took out of the workflow has nothing left to try.
  defp fits?(example, steps) do
    given = Map.keys(example.input["given"] || %{})
    read = for %{options: options} <- example.expect, step = step(options), do: step
    Enum.all?(given ++ read, &(&1 in steps))
  end

  defp step(%{"step" => step}), do: step
  defp step(%{"path" => "steps." <> rest}), do: rest |> String.split(".") |> hd()
  defp step(_options), do: nil

  @doc "Adds the examples of `workflow`'s template to its `suite`; answers how many. One insert for all; one the suite holds already stays as it is, so two pages may bring them at once."
  @spec bring(struct(), struct()) :: non_neg_integer()
  def bring(suite, workflow) do
    rows =
      for example <- of(workflow),
          {:ok, fitting} <- [
            Expectations.fit(suite.subject, example.input, example.expect, suite.site_id)
          ],
          do: %{
            suite_id: suite.id,
            name: example.name,
            input: fitting.input,
            expect: Enum.map(fitting.expect, &Expected.dump/1),
            source: @source
          }

    added(rows, suite)
  end

  defp added([], _suite), do: 0

  defp added(rows, suite) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(rows, EvalCase, :copy,
        tenant: suite.site_id,
        authorize?: false,
        upsert?: true,
        upsert_identity: :one_name,
        upsert_fields: [],
        notify?: true,
        return_errors?: true
      )

    length(rows)
  end
end
