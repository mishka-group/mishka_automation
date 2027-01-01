# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Check.Links do
  @moduledoc """
  The check "Links resolve" (`text.links`, #336): it opens every web address the text leads to and
  says which do not answer, and in which paragraph each is.

  Each is asked once with a HEAD, and with a GET when the server does not answer that, through the
  one way a step reaches another server (`MishkaAutomation.StepType.Net`): never an address inside
  this network, at most three redirects, each checked again. Five at a time, at most `most` of them,
  each address once.

  | The address | The verdict |
  |---|---|
  | answers | pass |
  | answers 404 or 410, has no server, or points inside this network | fail, with where it is |
  | answers 500 or more, or not in time | no result: another time it may |
  | answers but turns a machine away (401, 403, 429, 999) | pass, and the sentence says so |
  | is a page of the site itself (`/about`), a mail or a phone address | not opened, and it says so |
  | none | skipped |

  Where words from outside the site may have chosen the links, only those to the site itself and to the hosts
  the run's own steps were sent to are opened (`:hosts` of the context, `MishkaAutomation.Guard.Floor.hosts/3`);
  the rest are said.

  What an address was asked with is not kept: an address is shown with no query.
  """

  use MishkaAutomation.Evals.Grader,
    key: "text.links",
    label: "Links resolve",
    summary: "Every link in the text leads to a page that answers.",
    kind: :verifier,
    runs_on: [:example, :step],
    profiles: [:light, :standard, :strict],
    pack: "content",
    settings: MishkaAutomation.Evals.Check.Links.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Evals.Check.{Read, Texts}
  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.StepType.Net

  @at_once 5
  @each_ms 8_000
  @gone [404, 410]
  @kept 20

  defmodule Options do
    @moduledoc "Which value is read, all of the step's output unless named, and how many links are opened."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :path, String.t(),
        default: "output",
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :most, integer(),
        default: 50,
        derives: "validate(integer, min_len=1, max_len=100)",
        doc: "The most links it opens; the rest are said, not opened."
    end
  end

  @impl true
  def expects(_options), do: gettext("Every link answers.")

  @impl true
  def short(%{status: :fail, measure: dead}) when is_number(dead),
    do: gettext("{$count} dead", count: trunc(dead))

  def short(_verdict), do: nil

  @impl true
  def grade(%{data: data}, %{path: path, most: most}, context) do
    case Read.value(data, path) do
      {:ok, value} ->
        value
        |> Texts.parts()
        |> Read.known(&(&1 |> links() |> own(context) |> judged(most, context)))

      {:none, missing} ->
        missing
    end
  end

  # Each address once, at its first place.
  defp links(parts) do
    for(%{where: where, links: links} <- parts, link <- links, do: {link, where})
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.split_with(fn {link, _where} -> web?(link) end)
  end

  defp web?("http://" <> _rest), do: true
  defp web?("https://" <> _rest), do: true
  defp web?(_inside), do: false

  defp own({web, inside}, %{hosts: hosts, site_id: site_id}) when is_list(hosts) do
    known? = &(Net.host(&1) in hosts or Origin.own_address?(&1, site_id))

    case Enum.split_with(web, fn {link, _where} -> known?.(link) end) do
      {[], [_one | _more]} -> :strangers
      {own, others} -> {own, others ++ inside}
    end
  end

  defp own(links, _context), do: links

  defp judged(:strangers, _most, _context),
    do:
      Verdict.skipped(
        gettext("Somebody outside the site may have chosen these links, so they were not opened.")
      )

  defp judged({[], []}, _most, _context),
    do: Verdict.skipped(gettext("There is no link to open."))

  defp judged({outside, inside}, most, context) do
    {asked, left} = Enum.split(outside, most)

    found =
      asked
      |> Task.async_stream(&opened(&1, context),
        max_concurrency: @at_once,
        timeout: @each_ms * 2 + 1_000,
        on_timeout: :kill_task,
        zip_input_on_exit: true
      )
      |> Enum.map(&answer/1)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    said(found, length(asked), length(left) + length(inside))
  end

  defp answer({:ok, answer}), do: answer

  defp answer({:exit, {{link, where}, _timeout}}),
    do: {:unknown, problem(link, where, gettext_noop("{$link} did not answer in time"))}

  defp opened({link, where}, context) do
    case Net.check_address(link) do
      :ok -> link |> ask("HEAD", context) |> again(link, context) |> read(link, where)
      {:error, why} -> {:dead, %{"said" => shown(link) <> ": " <> why, "where" => where}}
    end
  end

  defp ask(link, method, context),
    do:
      Net.request(%{
        method: method,
        url: link,
        timeout_ms: @each_ms,
        site_id: context[:site_id],
        stay: if(context[:hosts], do: :answer)
      })

  # A server that knows no HEAD, or says a page is gone to one, is asked for the page itself.
  defp again({:ok, %{status: status}}, link, context) when status >= 400,
    do: ask(link, "GET", context)

  defp again(answer, _link, _context), do: answer

  defp read({:ok, %{status: status}}, _link, _where) when status < 400, do: {:fine, nil}

  defp read({:ok, %{status: status}}, link, where) when status in @gone,
    do: {:dead, problem(link, where, gettext_noop("{$link} returns {$status}"), status)}

  defp read({:ok, %{status: status}}, link, where) when status in 500..599,
    do: {:unknown, problem(link, where, gettext_noop("{$link} returns {$status}"), status)}

  defp read({:ok, %{status: status}}, link, where),
    do: {:closed, problem(link, where, gettext_noop("{$link} returns {$status}"), status)}

  defp read({:refused, why}, link, where),
    do: {:dead, %{"said" => shown(link) <> ": " <> why, "where" => where}}

  defp read({:error, why}, link, where),
    do: {:unknown, %{"said" => shown(link) <> ": " <> why, "where" => where}}

  defp problem(link, where, sentence, status \\ nil),
    do: %{
      "said" => plain("default", sentence, link: shown(link), status: status),
      "where" => where
    }

  # An address as a person reads it: who signed in and what was asked are left out.
  defp shown(link) do
    uri = URI.parse(link)
    text = URI.to_string(%{uri | userinfo: nil, query: nil, fragment: nil})
    if String.length(text) > 120, do: String.slice(text, 0, 119) <> "…", else: text
  end

  defp said(%{dead: [_one | _more] = dead} = found, asked, left) do
    all = dead ++ Map.get(found, :unknown, [])

    Verdict.fail(dead_text(length(dead)),
      measure: length(dead),
      evidence: evidence(all, asked, left)
    )
  end

  defp said(%{unknown: [_one | _more] = unknown}, asked, left),
    do: Verdict.no_result(unknown_text(length(unknown)), evidence: evidence(unknown, asked, left))

  defp said(found, asked, left) do
    closed = Map.get(found, :closed, [])

    [answered(asked), turned_away(length(closed)), not_opened(left)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> Verdict.pass(evidence: evidence(closed, asked, left))
  end

  defp evidence(problems, asked, left),
    do: %{"opened" => asked, "not_opened" => left, "problems" => Enum.take(problems, @kept)}

  defp dead_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 link leads nowhere.}}\n* {{{$count} links lead nowhere.}}",
        count: count
      )

  defp unknown_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 link gave no answer, so nobody knows whether it works.}}\n* {{{$count} links gave no answer, so nobody knows whether they work.}}",
        count: count
      )

  defp answered(0), do: nil

  defp answered(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The link answers.}}\n* {{All {$count} links answer.}}",
        count: count
      )

  defp turned_away(0), do: nil

  defp turned_away(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 turns a machine away, so open it yourself.}}\n* {{{$count} turn a machine away, so open them yourself.}}",
        count: count
      )

  defp not_opened(0), do: nil

  defp not_opened(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 was not opened.}}\n* {{{$count} were not opened.}}",
        count: count
      )
end
