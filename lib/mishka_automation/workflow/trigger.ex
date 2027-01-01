# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Trigger do
  @moduledoc """
  How a workflow starts, one of the design's six ways (`MishkaAutomationWeb.Design.trigger_kind/1`),
  with the settings of that way. `builder/1` checks the type; `MishkaAutomation.Workflow.Definition`
  builds the settings with the module `settings_module/1` names.

  A workflow keeps a list of them (`triggers`); the first is its main start. Each is one start,
  known by its `key` (lowercase letters, digits and `_`, at most 40, unique in the list), which a
  run keeps as `start_key` and the trigger's row as its own (`MishkaAutomation.Trigger`), so
  moving or renaming its group never makes a new row. The main one's key is `"trigger"`
  (`main_key/0`), and may be left out; every other one names its own.

  `group` names the top-level group a run from this trigger starts in; the main one may leave it
  empty, which is the first top-level group (`MishkaAutomation.Workflow.Draft.start_group/1`).
  `entry` is the id of the step such a run begins at, filled by
  `MishkaAutomation.Workflow.Draft.compile/2`; the main one's is the definition's first step.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.Page.Fields

  @types ~w(manual schedule webhook event chat signal)
  @main_key "trigger"

  guardedstruct authorized_fields: true do
    field :type, String.t(),
      enforce: true,
      derives:
        "sanitize(trim, downcase) validate(enum=String[manual::schedule::webhook::event::chat::signal])"

    dynamic_field :settings, doc: "The settings of the type, built with `settings_module/1`."

    field :key, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[string, max_len=40, regex=^[a-z0-9_]+$])",
      doc: "The key of its start; the main one's is `\"trigger\"` when empty."

    field :group, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc: "The key of the top-level group it starts in; the first one when empty."

    field :entry, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=120])",
      doc: "The id of the step a run from it begins at."
  end

  @doc "The key of the main start, the first trigger's, which it may leave out."
  @spec main_key() :: String.t()
  def main_key, do: @main_key

  @doc """
  The key of the trigger at `place` (from 1) of a workflow's list, built or as stored: its own, or
  for the main one (place 1) without one `main_key/0`. `nil` for another one without a key.
  """
  @spec key(map(), pos_integer()) :: String.t() | nil
  def key(%__MODULE__{key: key}, place), do: keyed(key, place)
  def key(%{"key" => key}, place), do: keyed(key, place)
  def key(%{key: key}, place), do: keyed(key, place)
  def key(_trigger, place), do: keyed(nil, place)

  defp keyed(empty, 1) when empty in [nil, ""], do: @main_key
  defp keyed("", _place), do: nil
  defp keyed(key, _place), do: key

  @doc "Every trigger type."
  @spec types() :: [String.t()]
  def types, do: @types

  @doc "The guarded module of a trigger type's settings, or `nil` when it has none."
  @spec settings_module(String.t()) :: module() | nil
  def settings_module("manual"), do: nil
  def settings_module("schedule"), do: __MODULE__.Schedule
  def settings_module("webhook"), do: __MODULE__.Webhook
  def settings_module("event"), do: __MODULE__.Event
  def settings_module("chat"), do: __MODULE__.Chat
  def settings_module("signal"), do: __MODULE__.Signal

  @doc """
  Builds a trigger and its settings. The settings come back as their struct, or `nil` for
  `manual`, which takes none.
  """
  @spec build(term()) :: {:ok, t()} | {:error, [map()]}
  def build(raw) when is_map(raw) do
    with {:ok, trigger} <- builder(raw),
         {:ok, settings} <- build_settings(settings_module(trigger.type), trigger.settings) do
      {:ok, %{trigger | settings: settings}}
    end
  end

  def build(_raw), do: {:error, [error(gettext("The trigger must be a map."))]}

  defp build_settings(nil, settings) when settings in [nil, %{}], do: {:ok, nil}

  defp build_settings(nil, _settings),
    do: {:error, [error(gettext("A trigger by hand takes no settings."))]}

  defp build_settings(module, settings) do
    case module.builder(settings || %{}) do
      {:error, errors} when is_list(errors) -> {:error, Fields.plain(errors, module, __MODULE__)}
      built -> built
    end
  end

  @doc "What the Setup calls the settings of a start that have a limit, so a refusal names them so."
  @spec labels() :: %{atom() => String.t()}
  def labels do
    [:gather_most, :gather_seconds]
    |> Map.new(&{&1, Keyword.fetch!(gather_words(&1), :label)})
    |> Map.put(:timeout_ms, wait_label())
  end

  @doc "What the forms call how long an action waits for a workflow's answer."
  @spec wait_label() :: String.t()
  def wait_label, do: dgettext("mishka_gervaz", "Wait at most (ms)")

  @doc """
  The words of the Setup's fields of a start that gathers (`MishkaAutomation.Triggers.Gather`),
  in the builder; `[]` for any other field.
  """
  @spec gather_words(atom()) :: keyword()
  def gather_words(:gather), do: [label: gettext("Gather events: one run for many")]

  def gather_words(:gather_most),
    do: [label: gettext("At most this many in one run"), placeholder: "1000"]

  def gather_words(:gather_seconds),
    do: [label: gettext("Or after this many seconds"), placeholder: "10"]

  def gather_words(_name), do: []

  defp error(message), do: %{field: :trigger, action: :main_validator, message: message}

  defmodule Schedule do
    @moduledoc """
    Starts on a cron line, read in the site's own time zone (`timezone` is `site`, the default) or in
    another one this server knows (`MishkaAutomation.SiteClock`).
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.SiteClock

    guardedstruct authorized_fields: true do
      field :cron, String.t(),
        enforce: true,
        derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)",
        validator: {__MODULE__, :cron}

      field :timezone, String.t(),
        default: "site",
        derives: "sanitize(trim) validate(string, max_len=64)",
        validator: {__MODULE__, :timezone}

      field :missed, String.t(),
        default: "once",
        derives: "sanitize(trim, downcase) validate(enum=String[once::skip::each])"
    end

    @doc "Its Setup in the builder, which asks the cron line in words."
    @spec setup_form() :: module()
    def setup_form, do: MishkaAutomation.Builder.ScheduleSetup

    @doc false
    def cron(name, value) when is_binary(value) do
      with 5 <- value |> String.split(" ", trim: true) |> length(),
           {:ok, _expression} <- Crontab.CronExpression.Parser.parse(String.trim(value)) do
        {:ok, name, value}
      else
        count when is_integer(count) -> {:error, name, gettext("A cron line has five fields.")}
        {:error, _reason} -> {:error, name, gettext("This is not a cron line, like 0 9 * * 1.")}
      end
    end

    def cron(name, _value),
      do: {:error, name, gettext("This is not a cron line, like 0 9 * * 1.")}

    @doc false
    def timezone(name, value) do
      case is_binary(value) and SiteClock.known?(String.trim(value)) do
        true -> {:ok, name, value}
        false -> {:error, name, gettext("This server does not know that time zone.")}
      end
    end
  end

  defmodule Webhook do
    @moduledoc """
    Starts when a request reaches the trigger's own address. How the call is known to be real:
    `hmac_sha256`, a signature of the body made with the trigger's secret, in a header; `address`,
    the whole secret in the address; `none`, anyone with the address. The secret is kept sealed on
    the trigger's row (`MishkaAutomation.Trigger`), never in a definition. `respond` is what the
    caller is answered: `started` (`202` as the run starts) or `output`, what the workflow's "Answer
    the caller" step hands out (`MishkaAutomationWeb.Triggers.WebhookController`).

    In the builder's Inspector (`setup_keys/1`) and on the Triggers page
    (`MishkaAutomation.Triggers.TriggerForm`) the choices read in words (`verify_options/1`), and
    "Nothing" is offered only while the site lets a webhook go unchecked
    (`MishkaAutomation.Triggers.Defaults`, `signed`).

    A webhook that gathers its calls (`gather`, `MishkaAutomation.Triggers.Gather`) has no run to
    answer a call with, so it takes no `respond: "output"`.

    `channel` says which channel of the site its calls come from (the key of a
    `MishkaAutomation.Channel`), so the channel's window lists the workflow and its address
    (`MishkaAutomation.Channel.Listening`). It changes nothing of how a call is checked. The Setup
    offers it only on a site that has channels of its own.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.Settings.Channels
    alias MishkaAutomation.Triggers.Defaults
    alias MishkaAutomation.Workflow.Trigger
    alias MishkaCmsCoreWeb.Forms.GuardedKeys

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :verify, String.t(),
        default: "hmac_sha256",
        derives: "sanitize(trim, downcase) validate(enum=String[hmac_sha256::address::none])"

      field :respond, String.t(),
        default: "started",
        derives: "sanitize(trim, downcase) validate(enum=String[started::output])"

      field :channel, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc: "The channel of the site its calls come from, by its key."

      field :gather, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "One run for many (`MishkaAutomation.Triggers.Gather`), not one for each."

      field :gather_most, integer(),
        derives: "validate(optional=[integer, min_len=2, max_len=10000])",
        doc: "How many a gathered run holds at most, 1,000 when empty."

      field :gather_seconds, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=300])",
        doc: "How long the first of them waits for others, 10 seconds when empty."
    end

    @doc false
    def check(%{gather: true, respond: "output"}) do
      message =
        gettext(
          "A call that is gathered with others has no run of its own to answer with: answer at once, or gather nothing."
        )

      {:error, [%{field: :gather, action: :main_validator, message: message}]}
    end

    def check(attrs), do: {:ok, attrs}

    @doc """
    What a webhook's call is answered (`respond`), as `{words, stored value}`: at once that a run
    started (`202`), or with what the workflow's "Answer the caller" step hands out (`200`), or an
    address to ask later when it takes longer than the caller waits.
    """
    @spec respond_options() :: [{String.t(), String.t()}]
    def respond_options,
      do: [
        {dgettext("mishka_gervaz", "At once: the run started"), "started"},
        {dgettext("mishka_gervaz", "With what the step Answer the caller hands out"), "output"}
      ]

    @doc """
    How a webhook's call can be checked, as `{words, stored value}`: a signature or a secret
    address, and "Nothing" too when `signed?` is false (the site lets a webhook go unchecked).
    """
    @spec verify_options(boolean()) :: [{String.t(), String.t()}]
    def verify_options(signed?) do
      signed = [
        {dgettext("mishka_gervaz", "A signature in a header (recommended)"), "hmac_sha256"},
        {dgettext("mishka_gervaz", "A secret in the address"), "address"}
      ]

      case signed? do
        true -> signed
        false -> signed ++ [unchecked()]
      end
    end

    defp unchecked,
      do: {dgettext("mishka_gervaz", "Nothing: anyone with the address can start it"), "none"}

    @doc """
    The keys of its Setup in the builder (`MishkaAutomation.Builder.Typed.setup_keys/1`): `verify`
    is a select of `verify_options/1` for the site in `defaults` (`:site_id`). A trigger that
    already keeps `none` on a site that now needs a check keeps "Nothing" among the choices, so
    its value is not changed unseen.
    """
    @spec setup_keys(map()) :: [keyword()]
    def setup_keys(defaults) do
      signed? = Defaults.get("signed", defaults[:site_id])
      options = signed? |> verify_options() |> kept(defaults[:settings])
      channels = channel_options(defaults)

      for key <- GuardedKeys.keys(__MODULE__), key[:name] != :channel or channels != [] do
        case key[:name] do
          :verify ->
            Keyword.merge(key, options: options, label: gettext("How we know the call is real"))

          :respond ->
            Keyword.merge(key,
              options: respond_options(),
              label: gettext("What the caller is answered")
            )

          :channel ->
            Keyword.merge(key,
              type: :select,
              mode: :search,
              options: [{gettext("No channel of this site"), ""} | channels],
              label: gettext("Hears for the channel")
            )

          name ->
            Keyword.merge(key, Trigger.gather_words(name))
        end
      end
    end

    # The site's channels, and the one the trigger names though the site has it no more.
    defp channel_options(defaults) do
      options = Channels.options(defaults[:site_id], defaults[:actor])

      case MishkaAutomation.Shapes.to_data(defaults[:settings]) do
        %{"channel" => key} when is_binary(key) and key != "" ->
          Enum.uniq_by(options ++ [{key, key}], &elem(&1, 1))

        _none ->
          options
      end
    end

    defp kept(options, settings) do
      case MishkaAutomation.Shapes.to_data(settings) do
        %{"verify" => "none"} -> Enum.uniq(options ++ [unchecked()])
        _other -> options
      end
    end
  end

  defmodule Event do
    @moduledoc """
    Starts on a CMS event, such as `blog:post:published` (`MishkaAutomation.Triggers.Events`),
    when `only_when` holds for the event's data (`MishkaAutomation.Triggers.OnlyWhen`, such as
    `language is "en"` or `title contains "sale"`); empty means always.

    In the builder's Inspector (`setup_keys/1`) the event is a search picker of the events a
    trigger may start on in the workflow's site, as the Triggers page offers them, 20 at a time,
    and "Only when" suggests the fields the chosen event hands.

    `own_changes` says what an event a run of this same workflow caused does
    (`MishkaAutomation.Engine.Origin`): `"skip"` (the default, also when empty) starts nothing,
    `"start"` starts the workflow again, up to the site's chain depth (`runs.event_depth`). The
    choices read in words (`own_changes_options/0`).

    With `gather` it starts one run over many events (`MishkaAutomation.Triggers.Gather`).

    ## An event that waits for an answer

    An event that asks before something happens (`MishkaAutomation.Triggers.Events.answering?/1`, such
    as `cms_core:page:before_create`) is answered, never heard in the background: `delivery` is
    `"answer"` for it and empty for any other, as `check/1` writes it from the event itself, so no
    trigger can say what its event cannot do. Its other settings (`MishkaAutomation.Triggers.Answer`):

      * `timeout_ms`, how long the action waits, 800 when empty, never above the site's
        `memory.answer_max_ms`;
      * `fallback`, what happens when no answer came in time: `"pass"` (the default) leaves everything
        as it came, `"refuse"` stops the action with the sentence in `refusal`. Only an event that
        hands a changeset can be refused.

    One that answers gathers nothing.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.Settings.Defaults
    alias MishkaAutomation.Triggers.Events
    alias MishkaAutomation.Workflow.Trigger
    alias MishkaCmsCoreWeb.Forms.GuardedKeys

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :event, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(:[a-z0-9_]+)+$)",
        doc:
          "The event, told of every such thing on the site; there is none for one form or one post."

      field :only_when, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=200])",
        validator: {__MODULE__, :only_when},
        doc:
          ~s(What must hold of what the event hands, written language is "en", status is not "draft" or title contains "sale"; several joined with and; empty: always.)

      field :own_changes, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[enum=String[skip::start]])"

      field :gather, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "One run for many (`MishkaAutomation.Triggers.Gather`), not one for each."

      field :gather_most, integer(),
        derives: "validate(optional=[integer, min_len=2, max_len=10000])",
        doc: "How many a gathered run holds at most, 1,000 when empty."

      field :gather_seconds, integer(),
        derives: "validate(optional=[integer, min_len=1, max_len=300])",
        doc: "How long the first of them waits for others, 10 seconds when empty."

      field :delivery, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[enum=String[answer]])",
        doc: "`answer` for an event that waits for one, written from the event itself."

      field :timeout_ms, integer(),
        derives: "validate(optional=[integer, min_len=50])",
        doc:
          "How long the action waits for the answer, in milliseconds; 800 when empty, and at most the site's longest wait."

      field :fallback, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[enum=String[pass::refuse]])",
        doc: "What happens when no answer came in time: `pass` (when empty) or `refuse`."

      field :refusal, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=200])",
        doc: "The sentence on the form when the fallback refuses."
    end

    @answer_settings [:timeout_ms, :fallback, :refusal]

    @doc false
    def check(%{event: event} = attrs) do
      case Events.fetch(event) do
        {:ok, %{answer: nil}} -> {:ok, Map.drop(attrs, [:delivery | @answer_settings])}
        {:ok, %{answer: answer}} -> answers(attrs, answer)
        :error -> {:ok, attrs}
      end
    end

    defp answers(%{gather: true}, _answer),
      do:
        refused(
          :gather,
          gettext("This event waits for its answer, so it cannot be gathered with others.")
        )

    defp answers(%{fallback: "refuse"}, answer) when answer != :changeset,
      do:
        refused(
          :fallback,
          gettext(
            "This event asks for a value, so there is nothing to refuse: leave it as it came."
          )
        )

    defp answers(%{fallback: "refuse"} = attrs, :changeset) do
      case Map.get(attrs, :refusal) do
        "" <> sentence when sentence != "" -> {:ok, Map.put(attrs, :delivery, "answer")}
        _none -> refused(:refusal, gettext("Write what the person reads when it is refused."))
      end
    end

    defp answers(attrs, _answer),
      do:
        {:ok,
         attrs
         |> Map.delete(:refusal)
         |> Map.put(:delivery, "answer")
         |> Map.update(:fallback, "pass", &(&1 || "pass"))}

    defp refused(field, message),
      do: {:error, [%{field: field, action: :main_validator, message: message}]}

    @doc """
    What happens when no answer came in time, as `{words, stored value}`: `pass` first, the default.
    `refuse` only for an event that hands a changeset (`t:MishkaAutomation.Triggers.Events.entry/0`).
    """
    @spec fallback_options(term()) :: [{String.t(), String.t()}]
    def fallback_options(:changeset),
      do: [
        {dgettext("mishka_gervaz", "Let it pass (recommended)"), "pass"},
        {dgettext("mishka_gervaz", "Refuse it, with this sentence"), "refuse"}
      ]

    def fallback_options(_value),
      do: [{dgettext("mishka_gervaz", "Leave the value as it came"), "pass"}]

    @doc "What a run's own change does, as `{words, stored value}`; `skip` first, the default."
    @spec own_changes_options() :: [{String.t(), String.t()}]
    def own_changes_options do
      [
        {dgettext("mishka_gervaz", "Starts nothing (recommended)"), "skip"},
        {dgettext("mishka_gervaz", "Starts it again, up to the site's chain limit"), "start"}
      ]
    end

    @doc false
    def only_when(name, value) do
      case MishkaAutomation.Triggers.OnlyWhen.parse(value) do
        {:ok, _rule} ->
          {:ok, name, value}

        :error ->
          {:error, name,
           gettext(
             ~s(Write a condition like language is "en", or leave it empty. It knows is, is not and contains, joined with and, each value in quotes.)
           )}
      end
    end

    @doc """
    The keys of its Setup in the builder (`MishkaAutomation.Builder.Typed.setup_keys/1`): every
    field, with `event` a searchable select of the site's events
    (`MishkaAutomation.Triggers.Events.flat_options/2`, `defaults`' `site_id`) on the whole width
    of the rail, so each event reads on one line, and `only_when`'s
    placeholder a condition on the first field the kept event hands. An event the trigger keeps
    that is no longer offered (its extension was removed) stays among the choices under its key,
    so it is not dropped unseen. Which fields there are follows what the form holds (`defaults`'
    `typed`) over what is kept, so they come as the event or the way without an answer is picked.
    """
    @spec setup_keys(map()) :: [keyword()]
    def setup_keys(defaults) do
      settings = now(defaults)
      kept = kept_event(settings)
      answer = Events.answer(kept)

      for key <- GuardedKeys.keys(__MODULE__), asked?(key[:name], answer, settings) do
        case key[:name] do
          :event ->
            Keyword.merge(key,
              type: :select,
              mode: :search,
              page_size: 20,
              options: Events.flat_options(Map.get(defaults, :site_id), kept),
              label: gettext("Which event"),
              placeholder: gettext("Search the events by name or key"),
              span: 2
            )

          :only_when ->
            Keyword.put(key, :placeholder, example(kept))

          :own_changes ->
            Keyword.merge(key,
              type: :select,
              options: own_changes_options(),
              label: gettext("A change its own run makes")
            )

          name when name in @answer_settings ->
            Keyword.merge(key, answer_words(name, answer, defaults[:site_id]))

          name ->
            Keyword.merge(key, Trigger.gather_words(name))
        end
      end
    end

    # An event that waits for an answer has its own three settings and none of a background start's.
    defp asked?(name, nil, _settings), do: name not in [:delivery | @answer_settings]
    defp asked?(:refusal, _answer, settings), do: refuses?(settings)

    defp asked?(name, _answer, _settings),
      do: name in [:event, :only_when, :timeout_ms, :fallback]

    defp refuses?(settings), do: match?(%{"fallback" => "refuse"}, settings)

    defp now(defaults) do
      [settings, typed] = for key <- [:settings, :typed], do: data(defaults[key])
      Map.merge(settings, typed)
    end

    defp data(%{} = settings), do: MishkaAutomation.Shapes.to_data(settings)
    defp data(_none), do: %{}

    @doc """
    The words of the Setup's fields of a start that answers (`MishkaAutomation.Triggers.Answer`), for
    an event answered the way `answer` says, on `site_id`.
    """
    @spec answer_words(atom(), term(), String.t() | nil) :: keyword()
    def answer_words(:timeout_ms, _answer, site_id),
      do: [
        label: Trigger.wait_label(),
        placeholder: to_string(Defaults.answer_ms(nil, site_id)),
        min: 50,
        max: Defaults.answer_max_ms(site_id)
      ]

    def answer_words(:fallback, answer, _site_id),
      do: [
        type: :select,
        options: fallback_options(answer),
        label: gettext("When no answer came in time")
      ]

    def answer_words(:refusal, _answer, _site_id),
      do: [label: gettext("What the person reads"), span: 2]

    defp kept_event(%{"event" => event}) when is_binary(event) and event != "", do: event
    defp kept_event(_none), do: nil

    defp example(nil), do: ~s(language is "en")

    defp example(event) do
      case Events.field_paths(event) do
        [field | _rest] -> ~s(#{field} is "...")
        [] -> ~s(language is "en")
      end
    end
  end

  defmodule Chat do
    @moduledoc """
    Starts on a message in a chat of the site: `channel` is one room (`"room.<id>"`) or every room of
    an account (`"account.<id>"`, `MishkaAutomation.Channels.Rooms`), and `starts_with` leaves out
    every message that does not start with that text, whatever its case.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.Channels.Rooms
    alias MishkaCmsCoreWeb.Forms.GuardedKeys

    guardedstruct authorized_fields: true do
      field :channel, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=120)",
        doc: "A room or every room of an account, by its key."

      field :starts_with, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=120])"
    end

    @doc """
    The keys of its Setup in the builder (`MishkaAutomation.Builder.Typed.setup_keys/1`): `channel`
    is a picker of the site's rooms, and a room that is not there any more stays among the choices.
    """
    @spec setup_keys(map()) :: [keyword()]
    def setup_keys(defaults) do
      kept = MishkaAutomation.Shapes.to_data(defaults[:settings] || %{})["channel"]
      places = defaults[:site_id] |> Rooms.places(defaults[:actor]) |> Rooms.with_kept(kept)

      for key <- GuardedKeys.keys(__MODULE__) do
        case key[:name] do
          :channel ->
            Keyword.merge(key,
              type: :select,
              mode: :search,
              page_size: 20,
              options: places,
              label: gettext("Where it listens"),
              placeholder: gettext("Search the rooms of this site's chats"),
              span: 2
            )

          :starts_with ->
            Keyword.merge(key,
              label: gettext("Only when it starts with"),
              placeholder: "/order"
            )
        end
      end
    end
  end

  defmodule Signal do
    @moduledoc "Starts on a named signal another workflow or an extension sends."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :name, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"
    end
  end
end
