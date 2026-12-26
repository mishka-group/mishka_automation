# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.VerifierRows do
  @moduledoc """
  The verifiers of an example, the checks that run something real, as the rows a person fills
  (`MishkaAutomation.Evals.Page.WorkflowCaseForm`): which one, what it looks at, and whether the
  example may still pass without it (`"soft"`).

    * `offered/0`: the installed verifiers a case can take, `{words, key}`: those that read an example
      and say what they look at with a `path` of their settings;
    * `rows/1` and `expect/2`: an example's `expect` as rows, and back. What else its settings hold, such
      as how many links it opens, stays as it was;
    * `ours?/1`: whether a check of an `expect` is one of these.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Plugins

  @doc "The installed verifiers a case can take, `{words, key}`."
  @spec offered() :: [{String.t(), String.t()}]
  def offered do
    for grader <- Plugins.all(:checks), offered?(Plugins.values(grader)) do
      {grader.info().label, Plugins.values(grader).key}
    end
  end

  defp offered?(%{kind: :verifier, runs_on: on, settings: settings}) when not is_nil(settings),
    do: :example in on and Code.ensure_loaded?(settings) and path?(settings)

  defp offered?(_other), do: false

  defp path?(settings),
    do: function_exported?(settings, :__struct__, 0) and is_map_key(settings.__struct__(), :path)

  @doc "Whether `check` of an example's `expect` is a verifier a row can say."
  @spec ours?(map()) :: boolean()
  def ours?(%{"check" => key}) do
    case Plugins.fetch(:checks, key) do
      {:ok, grader} -> grader |> Plugins.values() |> offered?()
      :error -> false
    end
  end

  @doc "The rows of an example's `expect`."
  @spec rows([map()] | nil) :: [map()]
  def rows(expect) do
    for check <- expect || [], ours?(check) do
      %{
        "check" => check["check"],
        "path" => (check["options"] || %{})["path"],
        "soft" => check["must"] == false
      }
    end
  end

  @doc "The checks of filled `rows`, or what is wrong with the first of them. `before` is what the example expected."
  @spec expect([map()], [map()] | nil) :: {:ok, [map()]} | {:error, String.t()}
  def expect([], _before), do: {:error, gettext("Pick a verifier and what it looks at.")}

  def expect(rows, before) do
    kept =
      for %{"check" => key, "options" => %{} = options} <- before || [],
          into: %{},
          do: {{key, options["path"]}, options}

    offered = MapSet.new(offered(), &elem(&1, 1))

    rows
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {row, number}, {:ok, checks} ->
      case expected(row, kept, offered) do
        {:ok, check} -> {:cont, {:ok, [check | checks]}}
        {:error, why} -> {:halt, {:error, numbered(number, why)}}
      end
    end)
    |> case do
      {:ok, checks} -> {:ok, checks |> Enum.reverse() |> Enum.uniq()}
      error -> error
    end
  end

  defp expected(%{"path" => "" <> path, "check" => key} = row, kept, offered) when path != "" do
    case key in offered do
      true ->
        options = kept |> Map.get({key, path}, %{}) |> Map.put("path", path)
        must = row["soft"] not in [true, "true"]
        {:ok, %{"check" => key, "options" => options, "must" => must}}

      false ->
        {:error, gettext("pick a verifier.")}
    end
  end

  defp expected(_row, _kept, _offered), do: {:error, gettext("say what it looks at.")}

  defp numbered(number, why),
    do: plain("default", gettext_noop("Verifier {$n}: {$why}"), n: number, why: why)
end
