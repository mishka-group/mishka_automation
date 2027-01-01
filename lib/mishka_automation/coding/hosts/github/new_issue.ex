# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.NewIssue do
  @moduledoc """
  The step type `github.new_issue`: what a call of a repository's webhook says of an issue or a pull
  request that was opened, or whose title or text was edited, before any model reads it.

  | Outcome | When |
  |---|---|
  | `check` | somebody who may not write to the repository wrote it, and the day's limits are not reached |
  | `known` | who wrote it may write to the repository, so it needs no check |
  | `writer_over` | the first one over the writer's limit of the day: a person is asked |
  | `all_over` | the first one over the repository's limit of the day: a person is asked |
  | `held` | over a limit, and a person is or was asked for it already; it waits |
  | `none` | anything else; `why` says what |

  The call only names the issue: its words and who wrote it are read from GitHub with the site's
  connection. The words are handed on without the letters nobody sees, and cut to `letters`; `cut` says
  so. `seal` names the whole title and text as they are now, for a later step that acts only on what was
  read (`seen` of `MishkaAutomation.Coding.Hosts.GitHub.Issue`).

  The limits are counted by `MishkaAutomation.Arrivals`, over the site's day. A person who says "check
  them all the same" has them handed on by `MishkaAutomation.Coding.Hosts.GitHub.HeldIssues`: each
  comes back to this step through a signal, with no limit. A signal that names an issue no person let go
  is none.

  The webhook sends the events "Issues" and "Pull requests". The token may read Metadata, Issues and
  Pull requests. A try in the sandbox reads for real and counts nothing. It takes a sample while the
  connection is not there or the repository has no such issue, and goes on with a closed one, so the
  steps after this one are tried; its line in the log says so.
  """

  use MishkaAutomation.StepType,
    key: "github.new_issue",
    label: "Look at a new issue",
    summary:
      "Reads the issue or pull request a GitHub webhook tells of, and holds back what comes over the day's limits.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    outcomes: ["check", "known", "writer_over", "all_over", "held", "none"],
    settings: MishkaAutomation.Coding.Hosts.GitHub.NewIssue.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Arrivals
  alias MishkaAutomation.Coding.Hosts.GitHub.{Pulls, Repository, Signed}
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools.Handed

  @door "github"
  @title 300

  defmodule Settings do
    @moduledoc "The connection, the repository, the call of the webhook and the day's limits."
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

      field :event, String.t(),
        default: "{{input}}",
        derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
        doc: "Where the run holds what the webhook sent."

      field :each_writer, integer(),
        default: 5,
        derives: "validate(integer, min_len=1, max_len=1000)",
        doc: "How many of one person are checked in a day."

      field :each_day, integer(),
        default: 30,
        derives: "validate(integer, min_len=1, max_len=10000)",
        doc: "How many of the whole repository are checked in a day."

      field :letters, integer(),
        default: 4000,
        derives: "validate(integer, min_len=200, max_len=20000)",
        doc: "How many letters of its text are handed on at most."
    end
  end

  defmodule Output do
    @moduledoc "What a Look at a new issue step hands on."
    use GuardedStruct

    guardedstruct do
      field :number, integer(), derives: "validate(optional=[integer])", doc: "Its number."
      field :title, String.t(), derives: "validate(optional=[string])", doc: "Its title."

      field :text, String.t(),
        derives: "validate(optional=[string])",
        doc: "What it says, at most as many letters as the step hands on."

      field :cut, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "Whether it says more than `text` holds."

      field :by, String.t(), derives: "validate(optional=[string])", doc: "Who wrote it."
      field :url, String.t(), derives: "validate(optional=[string])", doc: "Its address."

      field :pull, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "Whether it is a pull request."

      field :seal, String.t(),
        derives: "validate(optional=[string])",
        doc: "What names its words as they are now; other words have another."

      field :waiting, integer(),
        derives: "validate(optional=[integer])",
        doc: "Over a limit: how many wait for a person with it, itself counted."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why there is nothing to check."
    end
  end

  @impl StepType
  @doc "The issue."
  def output, do: Output

  @impl StepType
  def asked_by, do: "GitHub, issue, pull request, opened, edited, webhook, spam, limit, guard"

  @impl StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      connection: gettext("Connection"),
      repository: gettext("Repository"),
      event: gettext("What the webhook sent"),
      each_writer: gettext("Checked for one person a day"),
      each_day: gettext("Checked for the whole repository a day"),
      letters: gettext("Letters handed on at most")
    }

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
  @doc "Who opened it wrote its words; an answer without them has none."
  def words_of(_settings, nil), do: :outside
  def words_of(_settings, %{"title" => _words} = issue), do: {:outside, issue["by"]}
  def words_of(_settings, _no_words), do: :passes

  @impl StepType
  @doc "Its number and the counts beside it."
  def typed(_settings) do
    %{
      "number" => %{"number" => true},
      "cut" => %{"yes_no" => true},
      "pull" => %{"yes_no" => true},
      "waiting" => %{"number" => true}
    }
  end

  @impl StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings} = params, context) do
    data = Map.get(params, :input) || %{}
    event = %{"event" => settings.event} |> Helpers.filled(data) |> Map.get("event")

    case named(event, data["trigger"], settings, at(context)) do
      {:none, why} ->
        nothing(why)

      {_way, _number} = news ->
        if context[:sandbox] == true and
             Missing.missing?(settings.connection, context[:site_id]),
           do: {:ok, sampled(settings, not_connected(settings.connection))},
           else: looked(news, settings, context)
    end
  end

  # The run this step is of, as the day's count names it.
  defp at(context),
    do: %{
      site_id: context[:site_id],
      workflow_id: get_in(context, [:origin, :workflow_id]),
      run_id: context[:run_id],
      step_id: context[:step_id]
    }

  ## What a call names. Its words are not taken.

  # Only a signal's own start may name an issue that is checked with no limit, and only one a person let go.
  defp named(%{"held" => %{"number" => number} = held}, %{"type" => "signal"}, settings, at)
       when is_integer(number) do
    with true <- held["workflow"] == at.workflow_id,
         true <- Arrivals.let_go?(at, thing(settings, number)) do
      {:let_go, number}
    else
      false -> {:none, gettext("No person let this issue go.")}
    end
  end

  # An edited comment or review names its issue too.
  defp named(%{"comment" => _comment}, _trigger, _settings, _at), do: other_event()
  defp named(%{"review" => _review}, _trigger, _settings, _at), do: other_event()

  defp named(%{"repository" => %{"full_name" => name}} = event, _trigger, settings, _at)
       when is_binary(name) do
    cond do
      String.downcase(name) != String.downcase(settings.repository) ->
        {:none, gettext("The call is about another repository.")}

      number = opened(event) || edited(event) ->
        {:new, number}

      true ->
        other_event()
    end
  end

  defp named(_other, _trigger, _settings, _at), do: other_event()

  defp opened(%{"action" => "opened"} = event), do: number(event)
  defp opened(_event), do: nil

  defp edited(%{"action" => "edited", "changes" => %{} = changes} = event)
       when is_map_key(changes, "title") or is_map_key(changes, "body"),
       do: number(event)

  defp edited(_event), do: nil

  defp number(%{"issue" => %{"number" => number}}) when is_integer(number), do: number
  defp number(%{"pull_request" => %{"number" => number}}) when is_integer(number), do: number
  defp number(_event), do: nil

  defp other_event,
    do:
      {:none,
       gettext(
         "The call tells of no issue and no pull request that was opened or whose words changed."
       )}

  defp nothing(why), do: {:ok, %{outcome: "none", output: %{"why" => why}}}

  defp not_connected(name),
    do:
      plain("default", gettext_noop("A sample answer: \"{$name}\" is not connected yet."),
        name: name
      )

  defp sampled(%{repository: repository}, said) do
    %{
      outcome: "check",
      output: %{
        "number" => 1,
        "title" => gettext("A sample issue"),
        "text" => gettext("What is wrong, and how to see it."),
        "cut" => false,
        "by" => "somebody",
        "url" => "https://github.com/" <> repository <> "/issues/1",
        "pull" => false,
        "seal" => "",
        "sample" => true
      },
      log: [%{level: "warn", message: said}]
    }
  end

  ## Who wrote it, and how many came

  defp looked({way, number}, settings, context) do
    with {:ok, answer} <-
           Signed.ask(settings, context, &read(&1, settings.repository, way, number, context)) do
      case answer do
        :not_there -> {:ok, sampled(settings, Signed.no_such(settings.repository, number))}
        {:closed, issue} -> {:ok, tried_closed(issue, settings)}
        {:none, why} -> nothing(why)
        {:known, issue} -> {:ok, %{outcome: "known", output: output(issue, settings)}}
        {:check, issue} -> counted(way, issue, settings, context)
      end
    end
  end

  # A real run stops at a closed one.
  defp tried_closed(issue, settings),
    do: %{
      outcome: "check",
      output: output(issue, settings),
      log: [
        %{
          level: "warn",
          message:
            plain(
              "default",
              gettext_noop("It is closed. A real run would check nothing here."),
              []
            )
        }
      ]
    }

  defp read(client, repository, way, number, context) do
    case Repository.opened(client, repository, number) do
      {:ok, %{open?: false} = issue} when context.sandbox == true ->
        {:ok, {:closed, issue}}

      {:ok, %{open?: false}} ->
        {:ok, {:none, gettext("It is closed.")}}

      {:ok, %{person?: false}} ->
        {:ok, {:none, gettext("An app of the repository wrote it.")}}

      {:ok, issue} when way == :let_go ->
        {:ok, {:check, issue}}

      {:ok, issue} ->
        with {:ok, writer?} <- Pulls.writer?(client, repository, issue.by),
             do: {:ok, {if(writer?, do: :known, else: :check), issue}}

      {:error, _failure} = failed ->
        Signed.in_a_try(failed, client, repository, context)
    end
  end

  defp counted(way, issue, settings, context) do
    output = output(issue, settings)

    case way == :let_go or context[:sandbox] == true do
      true -> {:ok, %{outcome: "check", output: output}}
      false -> with {:ok, counted} <- count(issue, settings, context), do: said(counted, output)
    end
  end

  defp count(issue, settings, context) do
    settings
    |> thing(issue.number)
    |> Map.put(:writer, String.downcase(issue.by))
    |> then(
      &Arrivals.count(at(context), &1, %{writer: settings.each_writer, place: settings.each_day})
    )
  end

  defp thing(settings, number),
    do: %{
      door: @door,
      place: String.downcase(settings.repository),
      thing: Integer.to_string(number)
    }

  defp said({%{state: :held} = row, waiting}, output),
    do: {:ok, %{outcome: held(row), output: Map.put(output, "waiting", waiting)}}

  defp said({_within, _none}, output), do: {:ok, %{outcome: "check", output: output}}

  defp held(%{opens_card: false}), do: "held"
  defp held(%{held_for: :writer}), do: "writer_over"
  defp held(%{held_for: :place}), do: "all_over"

  defp output(issue, settings) do
    text = shown(issue.body)

    %{
      "number" => issue.number,
      "title" => issue.title |> shown() |> String.slice(0, @title),
      "text" => String.slice(text, 0, settings.letters),
      "cut" => String.length(text) > settings.letters,
      "by" => issue.by,
      "url" => issue.url,
      "pull" => issue.pull?,
      "seal" => issue.seal
    }
  end

  defp shown(text), do: text |> Lines.received_text() |> Handed.visible()
end
