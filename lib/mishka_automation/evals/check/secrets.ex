# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Secrets do
  @moduledoc """
  The check "It holds no key or token" (`text.secrets`, #337): no text of the value holds the shape
  of a secret, code included (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`, the shapes the hub
  refuses to keep). It says the field and never what it found.

  It is a check of security (`security: true`), so one person can't mark what it finds as known
  (`MishkaAutomation.Finding`).
  """

  use MishkaAutomation.Evals.Grader,
    key: "text.secrets",
    label: "It holds no key or token",
    summary: "No text holds the shape of a secret.",
    runs_on: [:example, :step],
    profiles: [:light, :standard, :strict],
    pack: "content",
    security: true,
    settings: MishkaAutomation.Evals.Check.Secrets.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.{Read, Records}
  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  @kept 50

  defmodule Options do
    @moduledoc "Which value is read, all of the step's output unless named."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :path, String.t(),
        default: "output",
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"
    end
  end

  @impl true
  def expects(_options), do: gettext("No text holds a key or a token.")

  @impl true
  def grade(%{data: data}, %{path: path}, _context) do
    case Read.value(data, path) do
      {:ok, value} -> value |> held() |> judged()
      {:none, missing} -> missing
    end
  end

  defp held(value) do
    for {id, record} <- Records.each(value),
        {at, text} <- texts(record, []),
        PrivateShapes.without_keys(text) != text,
        do: Records.mark(problem(Enum.join(at, ", ")), id)
  end

  defp problem(where), do: %{"said" => gettext("A key or a token stands here"), "where" => where}

  defp judged([]), do: Verdict.pass(gettext("No text holds a key or a token."))

  defp judged(problems) do
    count = length(problems)

    Verdict.fail(
      gettext(
        ".input {$count :number}\n.match $count\none {{A key or a token stands in 1 place.}}\n* {{A key or a token stands in {$count} places.}}",
        count: count
      ),
      measure: count,
      evidence: %{"problems" => Enum.take(problems, @kept)}
    )
  end

  defp texts(%{} = map, at) do
    map
    |> Enum.sort()
    |> Enum.flat_map(fn {name, value} -> texts(value, at ++ [to_string(name)]) end)
  end

  defp texts(list, at) when is_list(list) do
    list
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {value, index} -> texts(value, at ++ [to_string(index)]) end)
  end

  defp texts(text, at) when is_binary(text), do: [{at, text}]
  defp texts(_other, _at), do: []
end
