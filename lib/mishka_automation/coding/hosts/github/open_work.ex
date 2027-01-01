# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.OpenWork do
  @moduledoc """
  The step type `github.open_work`: looks whether something is being built already, before anybody
  builds it twice. It compares the title it is given with the open issues and pull requests of a GitHub
  repository (the 300 touched last) and with the site's own coding tasks for that repository that are
  not over, by their words (`MishkaAutomation.Coding.Alike`). It asks no model and writes nothing.

  With the number of the issue it is about, that issue is left out, and a task or a pull request that
  is for it is found whatever its title.

  | Outcome | When |
  |---|---|
  | `found` | something open is about the same thing |
  | `none` | nothing is |

  It signs in with a connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`), and each call is kept on the connection's page. The
  coding tasks are read as the run's person: one who may not read them finds none of them. A try in the
  sandbox looks for real, and takes a sample while the connection is not there.
  """

  use MishkaAutomation.StepType,
    key: "github.open_work",
    label: "Look for open work",
    summary:
      "Looks for an open issue, pull request or coding task about the same thing, before anyone builds it twice.",
    kind: :check,
    effect: :none,
    repeat: :harmless,
    outcomes: ["found", "none"],
    words: :outside,
    settings: MishkaAutomation.Coding.Hosts.GitHub.OpenWork.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Coding.Alike
  alias MishkaAutomation.Coding.Hosts.GitHub.{Repository, Signed}
  alias MishkaAutomation.CodingTask
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomationWeb.Routes

  @shown 10
  @tasks 300

  defmodule Settings do
    @moduledoc "The connection, the repository, and what it is about."
    use GuardedStruct

    alias MishkaAutomation.Coding.Hosts.GitHub.Signed

    guardedstruct authorized_fields: true, main_validator: {Signed, :check_repository} do
      field :connection, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :repository, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=140)",
        doc: "The repository, as `owner/name`."

      field :title, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)",
        doc: "What it is about, in the words of a title."

      field :issue, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        doc: "The number of the issue it is about, when there is one."
    end
  end

  defmodule Output do
    @moduledoc "What a Look for open work step hands on: what it found."
    use GuardedStruct

    guardedstruct do
      field :count, integer(), derives: "validate(integer)", doc: "How many it found."

      field :found, list(),
        derives: "validate(list)",
        doc:
          "The closest #{10} of them, each with kind (issue, pull_request or task), number, title and url."

      field :lines, String.t(),
        derives: "validate(string)",
        doc: "The same as a text, one a line."

      field :all, boolean(),
        derives: "validate(boolean)",
        doc: "Whether everything open was looked at; false when the repository has more than 300."
    end
  end

  @impl StepType
  @doc "What it found."
  def output, do: Output

  @impl StepType
  def asked_by, do: "duplicate, already open, same issue, dedupe, GitHub, search issues"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      title: gettext("What it is about"),
      issue: gettext("Issue it is about")
    }

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl StepType
  @doc "The fields a record of `found` has."
  def lists(_settings), do: %{"found" => ~w(kind number title url)}

  @impl StepType
  @doc "The Setup's keys: Connection a choice of the site's GitHub connections."
  def setup_keys(context), do: Signed.setup_keys(Settings, context)

  @impl StepType
  @doc "The connection the site has instead, when none of them is of the kind it takes."
  defdelegate setup_need(context), to: Signed, as: :need

  @impl StepType
  @doc "Why it cannot run now: the site switched its coding agents off."
  def cannot(_settings, context), do: Signed.cannot(context)

  @impl StepType
  @doc "How many it found, and whether it read them all."
  def typed(_settings), do: %{"count" => %{"number" => true}, "all" => %{"yes_no" => true}}

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    case context[:sandbox] == true and
           Missing.missing?(settings.connection, context[:site_id]) do
      true -> {:ok, sampled(settings)}
      false -> look(settings, params, context)
    end
  end

  defp sampled(%{connection: name, repository: repository}) do
    {:ok, %{output: output} = found} =
      found(
        [
          %{
            kind: :issue,
            number: 1,
            title: gettext("A sample issue"),
            url: "https://github.com/" <> repository <> "/issues/1",
            closes: []
          }
        ],
        true
      )

    said =
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

    Map.merge(found, %{
      output: Map.put(output, "sample", true),
      log: [%{level: "warn", message: said}]
    })
  end

  defp look(settings, params, context) do
    data = Map.get(params, :input) || %{}
    title = settings.title |> Helpers.written(data) |> String.trim()

    with {:ok, number} <- number(settings.issue, data),
         {:ok, open} <-
           Signed.ask(settings, context, &Repository.open_work(&1, settings.repository)) do
      settings.repository
      |> tasks(context)
      |> Kernel.++(open.work)
      |> Alike.among(title, number)
      |> found(not open.more?)
    end
  end

  # A number the run does not have, such as a start with no issue, is none; other words are refused.
  defp number(issue, data) do
    case issue |> Helpers.written(data) |> String.trim() |> String.trim_leading("#") do
      "" ->
        {:ok, nil}

      written ->
        case Integer.parse(written) do
          {number, ""} when number > 0 ->
            {:ok, number}

          _other ->
            {:error,
             %{
               message: gettext("The issue it is about is given by its number."),
               retryable: false
             }}
        end
    end
  end

  defp tasks(repository, %{site_id: site_id, actor: actor}) do
    CodingTask
    |> Ash.Query.filter(repository == ^repository and state not in ^CodingTask.ended())
    |> Ash.Query.select([:id, :number, :title])
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.limit(@tasks)
    |> Ash.read(tenant: site_id, actor: actor, page: false)
    |> case do
      {:ok, tasks} ->
        for %{id: id, number: number, title: title} <- tasks,
            do: %{
              kind: :task,
              number: number,
              title: title,
              url: Routes.coding_job_path(id),
              closes: []
            }

      {:error, _not_allowed} ->
        []
    end
  end

  defp found(work, all?) do
    shown = Enum.take(work, @shown)

    {:ok,
     %{
       outcome: if(work == [], do: "none", else: "found"),
       output: %{
         "count" => length(work),
         "found" => Enum.map(shown, &record/1),
         "lines" => Enum.map_join(shown, "\n", &line/1),
         "all" => all?
       }
     }}
  end

  defp record(%{kind: kind} = work) do
    work
    |> Map.take([:number, :title, :url])
    |> Map.new(fn {name, value} -> {Atom.to_string(name), value} end)
    |> Map.put("kind", Atom.to_string(kind))
  end

  defp line(%{kind: kind, title: title, url: url} = work),
    do: "#{name(kind)}#{numbered(work)}: #{String.slice(title, 0, 120)} #{url}"

  defp name(:issue), do: gettext("Issue")
  defp name(:pull_request), do: gettext("Pull request")
  defp name(:task), do: gettext("Coding task")

  defp numbered(%{number: nil}), do: ""
  defp numbered(%{number: number}), do: " #" <> Integer.to_string(number)
end
