# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Human do
  @moduledoc """
  What the two human step types share: the settings of a question to a person, the decision a
  step stops on, and how its timeout is read. `MishkaAutomation.StepType.Approval` asks yes or
  no; `MishkaAutomation.StepType.Question` asks for a form, an admin-made
  `MishkaAutomation.Schema`.

  `answered_by` names who may answer, each as `user:<id>`, `role:<name>` or
  `permission:<area>`; the Decisions page (#30) shows the card only to them. A step that names nobody
  asks the people of its workflow (`MishkaAutomation.Workflow.Answerers`), and is not published when that
  names nobody either. A step that sets no
  `timeout_hours` leaves `expires_at` empty, and the card takes the workflow's or the site's time
  when its wait opens (`MishkaAutomation.Resources.Changes.PutCard`).

  What the card shows of the run is the step's own words: `prompt`, and the optional `title`,
  `subject` ("What it wants to do"), `body`, a `picture` of the site's own media library, "Look at it"
  (`look_text`, `look_code`), `evidence`
  (rows of a `label` and a `value`, the card's "Evidence") and `risk`, the sentence that says what a
  yes leads to, in place of the one the card reads from the steps after it. Each may hold
  `{{path}}` placeholders, filled from the run when the card opens
  (`MishkaAutomation.StepType.Helpers.written/2`, as a notify step fills its words); a word left
  empty, or filled to nothing, is left out and the card reads it as before
  (`MishkaAutomation.Decisions.Card`). A row of evidence whose value the run does not hold stays, and
  says so: the person who answers sees that what should back the request is not there. When no word names
  a value of the run, the card shows what the step before it handed on (`shows_run?/1`,
  `c:MishkaAutomation.StepType.card_values/1`), so nobody says yes to what they did not see.

  `urgent` is for a card that should not wait behind the others: it carries a mark, stands first among
  the cards that are the person's own, and among the others
  (`MishkaAutomation.Resources.Calculations.DeckGroup`), and its notice and email say so. Only the step's author sets it: it is read from these settings alone, never from the
  run, an input or what a model wrote.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Schema
  alias MishkaAutomation.StepType.Helpers
  alias MishkaCmsCore.Runtime.Media.Derivatives

  @words [title: 160, subject: 2000, body: 20_000, risk: 500]

  guardedstruct authorized_fields: true do
    field :prompt, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=2000)"

    field :title, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=160])",
      doc: "The card's title. Empty takes the step's name."

    field :subject, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=2000])",
      doc: "What it wants to do, the card's large line. Empty takes the prompt."

    field :body, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=20000])",
      doc: "The words under it."

    field :look_text, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=20000])",
      doc: "A text the person opens with \"Look at it\", such as a draft."

    field :look_code, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=20000])",
      doc: "Code or data the person opens with \"Look at it\", shown as written, with Copy."

    field :picture, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=1000])",
      doc:
        "A picture the card shows: the path of a file of the site's media library, as `{{input.relative_path}}`. Any other address is left out."

    sub_field :evidence, list(struct()),
      structs: true,
      authorized_fields: true,
      doc: "What backs the request, shown beside it: a name and a value each." do
      field :label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

      field :value, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"
    end

    field :risk, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=500])",
      doc:
        "What answering yes leads to, in one sentence. Empty takes it from the steps after the card."

    field :answered_by, list(),
      enforce: true,
      derives:
        "sanitize(uniq) validate(list, not_empty, max_len=20, each=[string, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$])",
      doc:
        "Who may answer: a list of `user:<id>`, `role:<name>` (viewer, runner, editor or publisher) or `permission:<name>`; one of them is enough. Empty asks the people the workflow names."

    field :timeout_hours, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=720])",
      doc:
        "How long this step's card waits for an answer. Empty takes the workflow's, then the site's (24 hours unless set; `MishkaAutomation.Decisions.Settings`)."

    field :on_timeout, String.t(),
      default: "reject",
      derives: "sanitize(trim, downcase) validate(enum=String[reject::approve::fail])",
      doc:
        "What an approval does when nobody answers in time. A question times out as `timed_out`, or fails with `fail`."

    field :urgent, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its card is marked Urgent and stands before the others a person may answer. It is what the step says, never what the run holds."

    field :form, struct(),
      struct: Schema,
      doc:
        ~s(The form a question asks, none for an approval: {"fields": [{"name": "answer", "label": "Answer", "type": "text", "required": true}]}.)
  end

  @doc """
  The words of a human step's Setup, for the step types that use these settings (`labels/0` of
  `MishkaAutomation.StepType`).
  """
  @spec labels() :: %{atom() => String.t()}
  def labels,
    do: %{
      answered_by: gettext("Who answers its cards"),
      prompt: gettext("Prompt"),
      title: gettext("Card title"),
      subject: gettext("What it wants to do"),
      body: gettext("More about it"),
      look_text: gettext("Look at it: a text"),
      look_code: gettext("Look at it: code or data"),
      picture: gettext("A picture to show"),
      evidence: gettext("Evidence"),
      risk: gettext("What a yes leads to"),
      urgent: gettext("Urgent")
    }

  @doc """
  The decision a human step stops on, its words filled from the run's `data` (the step's input:
  `input`, `steps`, …), where a value under a name that reads like a secret is hidden, as on the
  run's page (`MishkaAutomation.Engine.Lines.received/1`). In a sandbox try that asks its starter
  (`stand_in: %{"mode" => "ask"}`, `MishkaAutomation.Engine.Sandbox`) it names only the person who
  started the run (`:actor`), as `user:<id>`, and keeps them in `sandbox_for`, so nobody else sees
  or answers it, a master included (`MishkaAutomation.Resources.Validations.MayAnswer`).
  """
  @spec decision(String.t(), t() | map(), map(), map()) :: map()
  def decision(kind, settings, data, context) do
    now = Map.get(context, :now) || DateTime.utc_now()
    data = Lines.received(data || %{})

    %{
      kind: kind,
      prompt: settings.prompt |> Helpers.written(data) |> String.slice(0, 2000),
      answered_by: settings.answered_by,
      form: settings.form,
      expires_at: expires_at(now, settings.timeout_hours)
    }
    |> Map.merge(words(settings, data))
    |> with_picture(filled(Map.get(settings, :picture), data, 1000), context[:site_id])
    |> urgent(Map.get(settings, :urgent))
    |> asking(context)
  end

  @doc """
  Whether a word of the card names a value of the run (`{{path}}`), so the card shows what it asks about. The
  run's own facts (`{{run.number}}`) are none.
  """
  @spec shows_run?(t()) :: boolean()
  def shows_run?(%__MODULE__{} = settings) do
    evidence = settings.evidence |> List.wrap() |> Enum.map(& &1.value)
    words = [settings.prompt, settings.picture, settings.look_text, settings.look_code | evidence]

    (words ++ Enum.map(@words, fn {name, _max} -> Map.get(settings, name) end))
    |> Enum.flat_map(&Helpers.placeholders/1)
    |> Enum.any?(&(not String.starts_with?(&1, "run.")))
  end

  # The card's own words, filled; one filled to nothing is left out.
  defp words(settings, data) do
    @words
    |> Enum.map(fn {name, max} -> {name, filled(Map.get(settings, name), data, max)} end)
    |> Enum.reject(fn {_name, text} -> is_nil(text) end)
    |> Map.new()
    |> with_look(look(settings, data))
    |> with_proof(proof(settings, data))
  end

  defp with_proof(words, []), do: words
  defp with_proof(words, proof), do: Map.put(words, :proof, proof)

  defp proof(settings, data) do
    for row <- List.wrap(Map.get(settings, :evidence)), text = filled(row.label, data, 120) do
      case filled(row.value, data, 80) do
        nil ->
          %{
            "text" => text,
            "value" => plain("default", gettext_noop("not in this run"), []),
            "tone" => "warn"
          }

        value ->
          %{"text" => text, "value" => value}
      end
    end
  end

  # Only a picture of the site's own library, so a card never makes a reader's browser ask a stranger's
  # server for one.
  defp with_picture(decision, "/uploads/" <> _file = path, site_id) when is_binary(site_id) do
    case Derivatives.dir(site_id, path) do
      {:ok, _folder} -> Map.put(decision, :picture, path)
      :error -> decision
    end
  end

  defp with_picture(decision, _none, _site_id), do: decision

  defp urgent(decision, true), do: Map.put(decision, :urgent, true)
  defp urgent(decision, _as_the_others), do: decision

  defp with_look(words, nil), do: words
  defp with_look(words, look), do: Map.put(words, :look, look)

  defp look(settings, data) do
    look =
      %{
        "text" => filled(Map.get(settings, :look_text), data, 20_000),
        "code" => filled(Map.get(settings, :look_code), data, 20_000)
      }
      |> Map.reject(fn {_key, text} -> is_nil(text) end)

    if look == %{}, do: nil, else: Map.put(look, "label", gettext("Look at it"))
  end

  defp filled(nil, _data, _max), do: nil

  defp filled(text, data, max) do
    case text |> Helpers.written(data) |> String.trim() |> String.slice(0, max) do
      "" -> nil
      filled -> filled
    end
  end

  defp asking(decision, %{sandbox: true, stand_in: %{"mode" => "ask"}, actor: %{id: id}}),
    do: Map.merge(decision, %{answered_by: ["user:" <> id], sandbox_for: id})

  defp asking(decision, _context), do: decision

  defp expires_at(_now, nil), do: nil
  defp expires_at(now, hours), do: DateTime.add(now, hours * 3600, :second)

  @doc "The error of a step that waited too long and was set to fail."
  @spec timed_out() :: String.t()
  def timed_out, do: gettext("Nobody answered in time.")
end
