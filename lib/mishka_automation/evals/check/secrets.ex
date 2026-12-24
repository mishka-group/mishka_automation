# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Secrets do
  @moduledoc """
  The check "It holds no key or token" (`text.secrets`, #337): no text of the value holds the shape
  of a secret, code included (`MishkaAutomation.Knowledge.Enricher.PrivateShapes`, the shapes the hub
  refuses to keep). It says the fields and never what it found: one key is one finding, with every
  field of its record it stands in.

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
  @beside ~w(card made usage)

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
        where <- places(record),
        do: Records.mark(problem(where), id)
  end

  # The fields of each key, one text for a key. What the engine keeps beside a step's own values
  # repeats them, so it is named only for a key that stands nowhere else.
  defp places(record) do
    held =
      for {at, text} <- texts(record, []),
          key <- PrivateShapes.keys(text),
          do: {key, at}

    held
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {_key, places} -> places |> Enum.uniq() |> own() |> said() end)
    |> Enum.sort()
  end

  defp own(places) do
    case Enum.reject(places, &(hd(&1 ++ [nil]) in @beside)) do
      [] -> places
      own -> own
    end
  end

  # The output itself is a text with no field.
  defp said([[]]), do: nil

  defp said(places) do
    fields = for [_name | _more] = at <- places, do: ~s("#{Enum.join(at, " › ")}")
    gettext("In {$fields}", fields: Enum.join(fields, ", "))
  end

  defp problem(where), do: %{"said" => gettext("A key or a token stands here"), "where" => where}

  defp judged([]), do: Verdict.pass(gettext("No text holds a key or a token."))

  defp judged(problems) do
    count = length(problems)

    Verdict.fail(
      gettext(
        ".input {$count :number}\n.match $count\none {{It holds 1 key or token.}}\n* {{It holds {$count} keys or tokens.}}",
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
