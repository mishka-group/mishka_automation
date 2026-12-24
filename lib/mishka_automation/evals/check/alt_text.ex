# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.AltText do
  @moduledoc """
  The check "Every image has alt text" (`text.alt_text`, #337): each picture of the text says what it
  shows, in HTML, in Markdown and in an editor's document. An image that is marked as decoration
  (`role="presentation"`, `aria-hidden="true"`) needs none. It names each image that has none by its
  field and its place among the images.
  """

  use MishkaAutomation.Evals.Grader,
    key: "text.alt_text",
    label: "Every image has alt text",
    summary: "Each image of the text says what it shows.",
    runs_on: [:example, :step],
    profiles: [:light, :standard, :strict],
    pack: "content",
    settings: MishkaAutomation.Evals.Check.AltText.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.Check.{Read, Records}
  alias MishkaAutomation.Evals.Verdict

  @kept 50
  @picture ~r/!\[(?<alt>(?:[^\]\\]|\\.)*)\]\([^)\s]+[^)]*\)/u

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
  def expects(_options), do: gettext("Every image says what it shows.")

  @impl true
  def grade(%{data: data}, %{path: path}, _context) do
    case Read.value(data, path) do
      {:ok, value} -> value |> images() |> judged()
      {:none, missing} -> missing
    end
  end

  # Every image, as `{record, where, whether it says what it shows}`.
  defp images(value) do
    for {id, record} <- Records.each(value),
        {field, found} <- fields(record, []),
        {named?, number} <- Enum.with_index(found, 1),
        do: {id, Enum.join(field ++ [image(number)], ", "), named?}
  end

  defp image(number), do: plain("default", gettext_noop("image {$n}"), n: number)

  defp judged([]), do: Verdict.skipped(gettext("There is no image."))

  defp judged(images) do
    case for {id, where, false} <- images, do: Records.mark(problem(where), id) do
      [] ->
        Verdict.pass(gettext("Every image says what it shows."))

      problems ->
        Verdict.fail(bare_text(length(problems)),
          measure: length(problems),
          evidence: %{"problems" => Enum.take(problems, @kept)}
        )
    end
  end

  defp problem(where), do: %{"said" => gettext("Image has no alt text"), "where" => where}

  defp bare_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 image has no alt text.}}\n* {{{$count} images have no alt text.}}",
        count: count
      )

  defp fields(%{"type" => "doc", "content" => blocks}, at) when is_list(blocks),
    do: [{at, Enum.flat_map(blocks, &nodes/1)}]

  defp fields(%{} = map, at) do
    map
    |> Map.drop(~w(card made usage))
    |> Enum.sort()
    |> Enum.flat_map(fn {name, value} -> fields(value, at ++ [to_string(name)]) end)
  end

  defp fields(list, at) when is_list(list) do
    list
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {value, index} -> fields(value, at ++ [to_string(index)]) end)
  end

  defp fields("{" <> _rest = text, at) do
    case JSON.decode(text) do
      {:ok, %{} = map} -> fields(map, at)
      _no_json -> [{at, written(text)}]
    end
  end

  defp fields(text, at) when is_binary(text), do: [{at, written(text)}]
  defp fields(_other, _at), do: []

  defp nodes(%{"type" => "image"} = node), do: [says?(get_in(node, ["attrs", "alt"]))]
  defp nodes(%{"content" => content}) when is_list(content), do: Enum.flat_map(content, &nodes/1)
  defp nodes(_other), do: []

  defp written(text), do: html(text) ++ markdown(text)

  defp html(text) do
    case String.contains?(text, "<img") do
      false ->
        []

      true ->
        text
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("img")
        |> LazyHTML.attributes()
        |> Enum.map(&(says?(attribute(&1, "alt")) or decoration?(&1)))
    end
  end

  defp decoration?(attributes),
    do:
      attribute(attributes, "role") in ["presentation", "none"] or
        attribute(attributes, "aria-hidden") == "true"

  defp attribute(attributes, name),
    do: attributes |> List.keyfind(name, 0, {name, nil}) |> elem(1)

  defp markdown(text) do
    for %{"alt" => alt} <- Regex.scan(@picture, text, capture: :all_names) |> Enum.map(&named/1),
        do: says?(alt)
  end

  defp named([alt]), do: %{"alt" => alt}

  defp says?(alt), do: is_binary(alt) and String.trim(alt) != ""
end
