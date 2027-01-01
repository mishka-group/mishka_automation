# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Questions do
  @moduledoc """
  The questions templates share (#34, "Questions of step 3"), so every template asks them the same
  way and puts the answer in the same place:

    * `approver`, "Who approves before it acts?": who answers its cards, as `role:<role>` of the
      workflow's project, `user:<id>` or `permission:<area>` (`MishkaAutomation.StepType.Human`).
      `approver_key/1` offers the roles of the project, "Only me" and the people of the site;
      `put_approver/2` names the answer on every step that asks a person.
    * `connection`, "Which connection do its steps use?": a connection of the site, by name.
      `connection_key/1` offers the site's connections that may be sent, after "The one it was
      saved with" (an empty answer); `put_connection/2` names the answer on every step that signs
      in with a connection.

  The options a template's steps take are asked the same way, each with its default, so a
  template's draft holds no fixed value the person could not change before it is made. A key
  marked `more: true` is drawn under "More options", closed until the person opens it
  (`MishkaAutomation.Template.Page.AnswersForm`):

    * the start of a scheduled template, `schedule_keys/1` and `schedule/1`: how often (the
      choices of a new workflow's trigger, `WorkflowParts.how_often_options/0`),
      a cron line when it is "A cron line", the time zone and what a missed time does;
    * a person's card, `card_keys/0` and `card/3`: its text, how long it waits and what an
      approval does when nobody answers;
    * a health check, `check_keys/0` and `check/2`: the status codes that count as well, how slow
      is too slow and a text the answer must hold.

  It also turns what a questions' guarded_struct refused into the sentences the page shows
  (`refused/2`), and lists the connections a draft names (`connections/1`), so a template saved
  from a workflow asks to connect them.

  `MishkaAutomation.Template.Questions.Saved` is the questions of a template a person saved: the
  ones its maker chose (`asked/1`), and `saved_draft/3` puts each answer in its place.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.{Plugins, SiteClock}
  alias MishkaAutomation.StepType.Net
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Triggers.HowOften
  alias MishkaAutomation.TriggerType.Schedule
  alias MishkaAutomationWeb.Templates.WorkflowParts

  require Ash.Query

  @default_approver "role:editor"
  @saved_asks [:connection, :approver]

  @doc "The answer \"Who approves\" starts with: the editors of the workflow's project."
  @spec default_approver() :: String.t()
  def default_approver, do: @default_approver

  @doc """
  The `:key_map` key of "Who approves before it acts?" for `context` (`%{site_id:, actor:}`):
  a choice of the project's roles, "Only me" and the site's people who may edit a workflow.
  """
  @spec approver_key(map()) :: keyword()
  def approver_key(context) do
    [
      name: :approver,
      type: :select,
      options: approver_options(context),
      label: gettext("Who approves before it acts?"),
      required: true
    ]
  end

  @doc "The answers of \"Who approves\" for `context`, as `{label, value}`."
  @spec approver_options(map()) :: [{String.t(), String.t()}]
  def approver_options(context) do
    roles = [
      {gettext("Editors of its project"), "role:editor"},
      {gettext("Publishers of its project"), "role:publisher"}
    ]

    roles ++ me(context[:actor]) ++ people(context)
  end

  defp me(%{id: id}), do: [{gettext("Only me"), "user:" <> id}]
  defp me(_actor), do: []

  defp people(%{site_id: site_id, actor: %{id: me} = actor}) when is_binary(site_id) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.for_read(:read_any, %{}, actor: actor)
    |> Ash.Query.filter(site_id == ^site_id and role in [:editor, :publisher] and user_id != ^me)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read()
    |> case do
      {:ok, members} -> members |> Enum.map(& &1.user_id) |> Enum.uniq() |> of_site(site_id)
      {:error, _error} -> []
    end
  end

  defp people(_context), do: []

  # A person who makes a template may not read the accounts themselves: they are read by id, and
  # only the site's own people are offered.
  defp of_site(ids, site_id) do
    accounts = MishkaAutomation.People.accounts(ids)

    for id <- ids,
        %{site_id: ^site_id, email: email} <- [accounts[id]],
        do: {to_string(email), "user:" <> id}
  end

  @doc """
  The keys of a scheduled template's start: how often, the cron line (when "A cron line" is
  picked), the time zone and what a missed time does, the last two under "More options". `context` is
  `%{site_id:, actor:}`.
  """
  @spec schedule_keys(map()) :: [keyword()]
  def schedule_keys(context) do
    [
      [
        name: :how_often,
        type: :select,
        options: WorkflowParts.how_often_options(),
        label: gettext("How often does it start?"),
        required: true
      ],
      [
        name: :cron,
        type: :text,
        label: gettext("The cron line, when you picked \"A cron line\""),
        placeholder: "0 9 * * 1"
      ],
      [
        name: :timezone,
        type: :select,
        mode: :search,
        options: SiteClock.options(context[:site_id]),
        label: gettext("Time zone"),
        more: true
      ],
      [
        name: :missed,
        type: :select,
        options: MishkaAutomation.Triggers.TriggerForm.missed_options(),
        label: gettext("When the server missed a time"),
        more: true
      ]
    ]
  end

  @doc "The settings of a schedule trigger from the built answers (`schedule_keys/1`)."
  @spec schedule(map()) :: map()
  def schedule(answers) do
    %{
      "cron" => cron(answers),
      "timezone" => answers.timezone,
      "missed" => answers.missed
    }
  end

  defp cron(answers), do: answers |> Map.take([:how_often, :cron]) |> HowOften.cron()

  @doc """
  When a scheduled template starts, in the words its trigger has on every page
  (`MishkaAutomation.TriggerType.Schedule.words/1`): "Every night at 02:00", or the cron line no such
  words say ("On the cron line 0 9-17 * * *"). A template's card begins with the words of its usual answers.
  """
  @spec schedule_words(map()) :: String.t()
  def schedule_words(answers) do
    cron = cron(answers)
    Schedule.words(cron) || gettext("On the cron line {$cron}", cron: cron)
  end

  @doc """
  The answers of a schedule checked together, as a guarded_struct's main validator gets them
  (before defaults, so a missing answer is its default): a cron line when "A cron line" is
  picked, and a time zone this server knows (`MishkaAutomation.Workflow.Trigger.Schedule`).
  """
  @spec check_schedule(map()) :: {:ok, map()} | {:error, map()}
  def check_schedule(attrs) do
    how_often = given(attrs, :how_often) || "15m"
    cron = given(attrs, :cron)
    schedule = MishkaAutomation.Workflow.Trigger.Schedule

    with :ok <- cron_given(how_often, cron),
         line = HowOften.cron(%{how_often: how_often, cron: cron}),
         {:ok, _line} <- named(schedule.cron(:cron, line)),
         {:ok, _zone} <-
           named(schedule.timezone(:timezone, given(attrs, :timezone) || SiteClock.same())) do
      {:ok, attrs}
    end
  end

  defp cron_given("cron", cron) when cron in [nil, ""],
    do: {:error, %{field: :cron, action: :not_empty, message: gettext("Give the cron line.")}}

  defp cron_given(_how_often, _cron), do: :ok

  @doc """
  The answer `key` of `attrs` as a main validator gets them: a text key from a form, an atom key
  from code; nil when not given.
  """
  @spec given(map(), atom()) :: term()
  def given(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))

  @doc """
  `attrs` when the answer `key` is a web address or is not among them (its default is taken), else
  why it is none, under its question.
  """
  @spec web_address(map(), atom()) :: {:ok, map()} | {:error, map()}
  def web_address(attrs, key) do
    with url when is_binary(url) <- given(attrs, key),
         {:error, %{message: message}} <- Net.url_setting(%{url: url}) do
      {:error, %{field: key, action: :url, message: message}}
    else
      _none_or_checked -> {:ok, attrs}
    end
  end

  defp named({:ok, _name, value}), do: {:ok, value}
  defp named({:error, field, message}), do: {:error, %{field: field, message: message}}

  @doc """
  The keys of a person's card, all under "More options": its text, how many hours it waits
  (empty takes the workflow's, then the site's) and what an approval does when nobody answers.
  """
  @spec card_keys() :: [keyword()]
  def card_keys do
    [
      [
        name: :prompt,
        type: :textarea,
        label: gettext("What the card says"),
        placeholder: gettext("Empty keeps the template's text"),
        more: true
      ],
      [
        name: :timeout_hours,
        type: :number,
        label: gettext("Hours the card waits for an answer"),
        placeholder: gettext("Empty takes the site's (24 hours)"),
        more: true
      ],
      [
        name: :on_timeout,
        type: :select,
        options: on_timeout_options(),
        label: gettext("When nobody answers in time"),
        more: true
      ]
    ]
  end

  @doc "What an approval may do when nobody answers in time."
  @spec on_timeout_options() :: [{String.t(), String.t()}]
  def on_timeout_options do
    [
      {gettext("Turn it down"), "reject"},
      {gettext("Approve it"), "approve"},
      {gettext("Stop the run as failed"), "fail"}
    ]
  end

  @doc """
  The settings of a person's card from the built answers (`card_keys/0`): `prompt` is the
  template's own text when the answer is empty, and an empty end time is left out.
  """
  @spec card(map(), String.t()) :: map()
  def card(answers, prompt) do
    %{
      "prompt" => filled(answers.prompt, prompt),
      "answered_by" => [answers.approver],
      "on_timeout" => answers.on_timeout
    }
    |> put_given("timeout_hours", answers.timeout_hours)
  end

  @doc """
  The keys of a health check, all under "More options": the status codes that count as well, how
  slow is too slow, and a text the answer must hold.
  """
  @spec check_keys() :: [keyword()]
  def check_keys do
    [
      [
        name: :expect_status,
        type: :text,
        label: gettext("Status codes that count as well"),
        placeholder: gettext("Empty: any 2xx, like 200, 204"),
        more: true
      ],
      [
        name: :max_latency_ms,
        type: :number,
        label: gettext("Too slow after (milliseconds)"),
        more: true
      ],
      [
        name: :contains,
        type: :text,
        label: gettext("The answer must hold this text"),
        placeholder: gettext("Empty: any text"),
        more: true
      ]
    ]
  end

  @doc """
  The settings of a health check from the built answers (`check_keys/0`), on `base` (its address
  or the path of the data that holds it).
  """
  @spec check(map(), map()) :: map()
  def check(answers, base) do
    base
    |> Map.put("max_latency_ms", answers.max_latency_ms)
    |> Map.put("expect_status", statuses(answers.expect_status))
    |> put_given("contains", answers.contains)
  end

  @doc "The status codes of an answer such as \"200, 204\", as numbers; `[]` for an empty one."
  @spec statuses(String.t() | nil) :: [integer()]
  def statuses(text) when is_binary(text) do
    text
    |> String.split([",", " "], trim: true)
    |> Enum.map(&String.to_integer/1)
  end

  def statuses(_text), do: []

  @doc """
  The status codes of a health check checked: numbers from 100 to 599, apart by commas.
  """
  @spec check_statuses(map()) :: {:ok, map()} | {:error, map()}
  def check_statuses(attrs), do: statuses_ok(given(attrs, :expect_status), attrs)

  defp statuses_ok(text, attrs) when is_binary(text) and text != "" do
    case Regex.match?(~r/^\s*[1-5][0-9]{2}(\s*[, ]\s*[1-5][0-9]{2})*\s*$/, text) do
      true ->
        {:ok, attrs}

      false ->
        {:error, %{field: :expect_status, message: gettext("Give status codes like 200, 204.")}}
    end
  end

  defp statuses_ok(_text, attrs), do: {:ok, attrs}

  defp filled(given, _default) when is_binary(given) and given != "", do: given
  defp filled(_given, default), do: default

  defp put_given(map, _key, value) when value in [nil, ""], do: map
  defp put_given(map, key, value), do: Map.put(map, key, value)

  @doc """
  `draft` with `approver` named as who answers on every step that asks a person
  (`kind: :human`); the draft as it is when there is no answer.
  """
  @spec put_approver(map(), String.t() | nil) :: map()
  def put_approver(draft, approver) when is_binary(approver) and approver != "" do
    steps =
      draft
      |> Map.get("steps", [])
      |> Enum.map(fn step ->
        case human?(step["type"]) do
          true ->
            settings = Map.put(step["settings"] || %{}, "answered_by", [approver])
            Map.put(step, "settings", settings)

          false ->
            step
        end
      end)

    Map.put(draft, "steps", steps)
  end

  def put_approver(draft, _approver), do: draft

  defp human?(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  @doc """
  The connections `draft`'s steps name (an HTTP step's `connection`), as needs of a template
  (`MishkaAutomation.Template`), one per name.
  """
  @spec connections(map()) :: [map()]
  def connections(draft) do
    draft
    |> Map.get("steps", [])
    |> Enum.map(&get_in(&1, ["settings", "connection"]))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq_by(&String.downcase/1)
    |> Enum.map(
      &%{
        kind: :connection,
        name: &1,
        help: gettext("A connection of this site, named in its steps."),
        connection_kind: "bearer"
      }
    )
  end

  @doc """
  The sentences the page shows for what the questions `module` refused (`errors`, as its
  `builder/1` hands them back), one `%{field:, message:}` for each answer, worded as a step's
  settings are (`MishkaAutomation.StepType.Page.Fields.refused/2`): "This is needed.", "This must be
  from 1 to 500.", or the template's own sentence. None holds the field's name in code: a form
  draws it under its question.
  """
  @spec refused(module(), term()) :: [%{field: atom() | nil, message: String.t()}]
  def refused(module, errors) do
    module
    |> Fields.refused(errors)
    |> Enum.uniq_by(&(&1.field || &1.message))
    |> Enum.map(&%{&1 | message: Fields.sentence(gettext("This"), &1.message)})
  end

  @doc """
  The `:key_map` key of "Which connection do its steps use?" for `context` (`%{site_id:, actor:}`):
  "The one it was saved with" (empty), then the site's connections that may be sent, by name (one
  read; none on All sites).
  """
  @spec connection_key(map()) :: keyword()
  def connection_key(context) do
    [
      name: :connection,
      type: :select,
      options: [{gettext("The one it was saved with"), ""} | site_connections(context)],
      label: gettext("Which connection do its steps use?")
    ]
  end

  @doc """
  The `:key_map` key of "Which connection does it call with?" for `context`, under "More
  options": `default`, the connection the template names (connected now or not), then the site's
  other connections that may be sent (one read; none on All sites). `kinds` narrows them to some
  kinds, for a template whose steps take no other. A site that has such a connection and none called
  `default` is asked for it in the open, with `first_connection/2` picked.
  """
  @spec service_key(map(), String.t(), [String.t()] | nil) :: keyword()
  def service_key(context, default, kinds \\ nil) do
    connections = site_connections(context, kinds)
    others = Enum.reject(connections, fn {name, _value} -> name == default end)
    first = if kinds, do: first_connection(default, Enum.map(connections, &elem(&1, 0)))

    key = [
      name: :connection,
      type: :select,
      label: gettext("Which connection does it call with?")
    ]

    case first do
      "" ->
        key ++ [options: [{gettext("Pick a connection"), ""} | others], required: true]

      name when name in [nil, default] ->
        key ++ [options: [{default, default} | others], more: true]

      _the_only_one ->
        key ++ [options: others, required: true]
    end
  end

  @doc """
  The connection a template that names `default` starts with, of the `names` the site has: `default` when it
  is one of them or there are none, else the only one, or `""` when a person must pick.

      iex> alias MishkaAutomation.Template.Questions
      iex> Questions.first_connection("GitHub", ["Our code", "github"])
      "GitHub"
      iex> Questions.first_connection("GitHub", ["Our code"])
      "Our code"
      iex> Questions.first_connection("GitHub", ["Our code", "Their code"])
      ""
  """
  @spec first_connection(String.t(), [String.t()]) :: String.t()
  def first_connection(default, names) do
    named? = Enum.any?(names, &(String.downcase(&1) == String.downcase(default)))

    case names do
      names when named? or names == [] -> default
      [only] -> only
      _several -> ""
    end
  end

  defp site_connections(context, kinds \\ nil)

  defp site_connections(context, [_kind | _more] = kinds),
    do: Repositories.connections(context, kinds)

  defp site_connections(%{site_id: site_id, actor: actor}, nil) when is_binary(site_id) do
    case MishkaAutomation.list_sendable_connections(tenant: site_id, actor: actor) do
      {:ok, rows} -> Enum.map(rows, &{to_string(&1.name), to_string(&1.name)})
      {:error, _error} -> []
    end
  end

  defp site_connections(_context, _kinds), do: []

  @doc """
  `draft` with `connection` named on every step that signs in with one (its `connection` setting
  is not empty); the draft as it is when the answer is empty.
  """
  @spec put_connection(map(), String.t() | nil) :: map()
  def put_connection(draft, connection) when is_binary(connection) and connection != "" do
    steps =
      draft
      |> Map.get("steps", [])
      |> Enum.map(fn
        %{"settings" => %{"connection" => named} = settings} = step
        when is_binary(named) and named != "" ->
          Map.put(step, "settings", Map.put(settings, "connection", connection))

        step ->
          step
      end)

    Map.put(draft, "steps", steps)
  end

  def put_connection(draft, _connection), do: draft

  @doc """
  The questions a saved template asks, from its row's `asks` (`MishkaAutomation.SavedTemplate`),
  in the order the form shows them: the connection, only when a step of its `draft` signs in, then
  who answers its cards.
  """
  @spec asked([String.t()] | nil, map() | nil) :: [atom()]
  def asked(asks, draft) do
    given = List.wrap(asks)

    Enum.filter(
      @saved_asks,
      &(Atom.to_string(&1) in given and (&1 != :connection or signs_in?(draft)))
    )
  end

  @doc "Whether a step of `draft` names a connection, so `put_connection/2` has a place for one."
  @spec signs_in?(map() | nil) :: boolean()
  def signs_in?(%{"steps" => steps}) when is_list(steps), do: Enum.any?(steps, &step_signs_in?/1)
  def signs_in?(_draft), do: false

  defp step_signs_in?(%{"settings" => %{"connection" => named}}),
    do: is_binary(named) and named != ""

  defp step_signs_in?(_step), do: false

  @doc """
  The draft a saved template makes from `draft` with the built `answers`: each question it `asks`
  puts its answer in its place, and a question it does not ask changes nothing.
  """
  @spec saved_draft(map(), [atom()] | nil, struct() | nil) :: map()
  def saved_draft(draft, asks, %{approver: approver, connection: connection}) do
    Enum.reduce(asks || [], draft, fn
      :approver, acc -> put_approver(acc, approver)
      :connection, acc -> put_connection(acc, connection)
    end)
  end

  def saved_draft(draft, _asks, _answers), do: draft

  @doc """
  The keys of the questions of a saved template: the ones `context` names in `asks`
  (`asked/1`), who approves when it names none.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    Enum.map(context[:asks] || [:approver], fn
      :approver -> approver_key(context)
      :connection -> connection_key(context)
    end)
  end

  defmodule Saved do
    @moduledoc """
    The questions of a template a person saved: who approves before it acts, and which connection
    its steps use (empty keeps the one it was saved with). Each has a default, so a question its
    maker did not choose is never asked.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :connection, String.t(),
        default: "",
        derives: "sanitize(trim) validate(string, max_len=80)"
    end
  end
end
