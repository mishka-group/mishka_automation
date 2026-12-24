# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CasesFile do
  @moduledoc """
  The cases of an eval suite as one JSON file ("Its cases as a file", #330, design board Suite): the
  shape an example has everywhere (`MishkaAutomation.Evals.Example`), so what is exported here can be
  imported into another suite of the same subject, or shipped by a plugin's source.

      {
        "subject": "workflow.steps",
        "suite": "A URL to a draft blog post",
        "cases": [
          {"name": "The mugs", "input": {"start": {"url": "…"}}, "expect": [{"check": "rule.holds", …}], "held": false}
        ]
      }

  An export has the private shapes in every input written over (`MishkaAutomation.Evals.Trial.cleaned/1`):
  an e-mail address, a phone number, a card. It holds no result and nothing that was read outside.

  An import goes case by case through `MishkaAutomation.EvalCase :add` and `:edit` as the person, so each
  is checked as one typed by hand, and keeps all of them or none. Whether a case may name a step or a
  memory of the workflow it came from is that suite's to say.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{EvalCase, EvalSuite, Scope}
  alias MishkaAutomation.Evals.Trial

  @most 500
  @bytes 2_000_000

  @typedoc "What an import did: how many cases it added, replaced, and left as they were."
  @type kept :: %{added: non_neg_integer(), replaced: non_neg_integer(), left: non_neg_integer()}

  @doc "The most bytes a file may have."
  @spec bytes() :: pos_integer()
  def bytes, do: @bytes

  @doc """
  The file of `suite`, for `MishkaCmsCoreWeb.DownloadController`, which read the suite as the person who
  asks: who may read a suite may read its cases.
  """
  @spec file(EvalSuite.t()) :: {:ok, map()}
  def file(suite) do
    {:ok,
     %{
       body: suite |> written() |> Jason.encode!(pretty: true),
       filename: "eval-cases-#{slug(suite)}.json",
       content_type: "application/json"
     }}
  end

  defp slug(suite) do
    case MishkaSlug.slugify(suite.name || suite.subject) do
      {:ok, slug} -> slug
      {:error, _nothing_left} -> suite.id
    end
  end

  @doc "What the file of `suite` holds: one read of its cases, by name, without those marked as wrong."
  @spec written(EvalSuite.t()) :: map()
  def written(suite) do
    cases =
      EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id and is_nil(wrong_at))
      |> Ash.Query.select([:name, :input, :expect, :held])
      |> Ash.Query.sort(name: :asc)
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    %{
      "subject" => suite.subject,
      "suite" => suite.name,
      "cases" =>
        for kase <- cases do
          %{
            "name" => kase.name,
            "input" => Trial.cleaned(kase.input),
            "expect" => kase.expect,
            "held" => kase.held
          }
        end
    }
  end

  @doc """
  Adds the cases of the file `body` to `suite` as `actor`. A case whose name the suite has is replaced
  with `replace?`, and left as it is without. Nothing is kept when one of them is refused: the sentence
  names it.
  """
  @spec import(String.t(), EvalSuite.t(), map(), boolean()) ::
          {:ok, kept()} | {:error, String.t()}
  def import(body, suite, actor, replace?) do
    with {:ok, cases} <- read(body, suite.subject) do
      there = there(suite, actor)
      kept(cases, &one(&1, there[&1["name"]], suite, actor, replace?))
    end
  end

  defp kept(cases, keep) do
    case Ash.transact(EvalCase, fn -> all_or_none(cases, keep) end) do
      {:ok, kept} -> {:ok, kept}
      {:error, %InvalidAttribute{message: sentence}} -> {:error, sentence}
    end
  end

  defp all_or_none(cases, keep) do
    Enum.reduce_while(cases, %{added: 0, replaced: 0, left: 0}, fn kase, kept ->
      case keep.(kase) do
        {:ok, did} -> {:cont, Map.update!(kept, did, &(&1 + 1))}
        {:error, error} -> {:halt, {:error, refused(kase, error)}}
      end
    end)
  end

  defp read(body, _subject) when byte_size(body) > @bytes,
    do: {:error, gettext("The file is too big: 2 MB at most.")}

  defp read(body, subject) do
    case JSON.decode(body) do
      {:ok, %{"subject" => ^subject, "cases" => [_first | _rest] = cases}}
      when length(cases) <= @most ->
        named(cases)

      {:ok, %{"subject" => ^subject, "cases" => [_first | _rest]}} ->
        {:error, gettext("The file has too many cases: {$most} at most.", most: @most)}

      {:ok, %{"subject" => ^subject}} ->
        {:error, gettext("The file has no case.")}

      {:ok, %{"subject" => _other}} ->
        {:error,
         gettext("These cases are about something else, so they cannot go in this suite.")}

      _not_ours ->
        {:error, gettext("This is not a file of eval cases.")}
    end
  end

  defp named(cases) do
    names = for %{"name" => name} <- cases, is_binary(name), do: name

    cond do
      length(names) != length(cases) -> {:error, gettext("Each case of the file needs a name.")}
      Enum.uniq(names) != names -> {:error, gettext("Two cases of the file have the same name.")}
      true -> {:ok, cases}
    end
  end

  defp there(suite, actor) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.read!(actor: actor, tenant: suite.site_id)
    |> Map.new(&{&1.name, &1})
  end

  defp one(kase, nil, suite, actor, _replace?) do
    input = Map.put(fields(kase), :suite_id, suite.id)

    with {:ok, _added} <- Scope.create(EvalCase, :add, input, actor, suite.site_id),
         do: {:ok, :added}
  end

  defp one(kase, %{origin: :hand} = there, _suite, actor, true) do
    with {:ok, _edited} <- Scope.update(there, :edit, fields(kase), actor), do: {:ok, :replaced}
  end

  defp one(_kase, _there, _suite, _actor, _replace?), do: {:ok, :left}

  defp fields(kase),
    do: %{
      name: kase["name"],
      input: kase["input"],
      expect: kase["expect"],
      held: kase["held"] == true
    }

  defp refused(kase, error) do
    InvalidAttribute.exception(field: :upload, message: refusal(kase, error))
  end

  defp refusal(kase, error) do
    gettext("Nothing was imported. The case \"{$name}\" is refused: {$why}",
      name: String.slice(kase["name"], 0, 120),
      why:
        error
        |> Ash.Error.to_error_class()
        |> MishkaGervaz.Errors.extract_error_message(EvalCase)
    )
  end
end
