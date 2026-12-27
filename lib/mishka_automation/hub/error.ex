# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Error do
  @moduledoc """
  The one shape of a call the door did not run (`MishkaAutomation.Hub.Call.run/4`), as `ash_lua`
  shapes an Ash error (`AshLua.Encoder.encode_error/1`), so a script handles it by its code
  (ADR 0029):

      Error.of({:refused, :not_found})
      #=> %{"class" => "not_found",
      #     "errors" => [%{"code" => "not_found", "fields" => [], "message" => "No tool of this name is open to you here: …"}]}

  `class` is one of `invalid` (the call sent what the tool does not take), `forbidden` (a rule, a
  check, a limit or the site keeps it), `not_found` (no tool or call of this name is the
  caller's) and `unknown` (the action itself failed). Each of `errors` has a stable `code`, the
  `fields` it is about and a `message` a person reads:

  | Door answer | `class` | `code` | `fields` |
  |---|---|---|---|
  | `:not_found`, `:call_not_found` | `not_found` | the reason | |
  | `{:slow_down, ms}` | `forbidden` | `slow_down`, with `wait_ms` | |
  | `{:person, line}`, `{:never, sentence}`, `{:blocked, sentence}`, `{:check, sentence}`, `{:uncertain, sentence}` | `forbidden` | `person`, `never`, `blocked`, `check`, `uncertain` | |
  | `:site` | `forbidden` | `site` | `site` |
  | `{:rejected, sentence}` | `forbidden` | `rejected` | |
  | `:rejected`, `:expired`, `:taken_back`, `:server_removed`, `:person_gone`, `:client_gone`, `:window_closed` | `forbidden` | the reason | |
  | `{:too_many_waiting, sentence}` | `forbidden` | `too_many_waiting` | |
  | `{:lapsed, sentence}`, `{:changed, sentence}`, `{:paused, sentence}` | `forbidden` | `lapsed`, `changed`, `paused` | |
  | `{:not_waiting, sentence}` | `forbidden` | `not_waiting` | |
  | `{:invalid, sentence, table}` | `invalid` | as the door's check named it | the keys |
  | `{:invalid, sentence}` | `invalid` | `invalid_input` | |
  | `{:failed, text}` | by its errors, see below | by each line | by each line |
  | `{:failed, %{"class" => …, "errors" => …}}` | as it came | | |

  An action's own failure comes as Ash AI's text (`AshAi.Tool.Errors.format/1`), one line an
  error, `field: what is wrong` for one about a field. Each line is one error, its `code` as
  `AshLua.Error` names that Ash error (`required`, `not_found`, `forbidden`, `no_such_input`,
  `unknown_field`, `invalid_filter_value`, `invalid_primary_key`, … else `invalid_attribute` for
  a field and `failed` for none), its `fields` the field, and its `message` one sentence
  ("Title is required."). The `class` is `forbidden`, `not_found` or `unknown` when an error
  says so, else `invalid`; a failure of the code itself says only the id the server log names.
  A refusal of the action's own policies says why when it is known (`because/1`): the policy's own
  sentence, or the permissions one of which the person lacks.
  A failure that comes as the error itself is read by `MishkaAutomation.Hub.Error.Raised`.
  A record the action did not find says so as a record ("No record of this id is here…", code
  `not_found`), never as a tool, and an id that is not an id at all ("Invalid value for identity
  argument id") is `invalid_input` naming that field.

  The door's own input, checked by guarded_struct (`MishkaAutomation.Hub.Strict`), is
  `input/3`: one error a rule it broke, `unknown_key`, `required`, `too_long`, `too_short`,
  `out_of_range` or `invalid_value`, each with the keys it names. The door's other checks of a
  call's arguments build theirs with `invalid/3`: a key the tool does not take is
  `unknown_key`, a `fields` name it does not answer `unknown_field`, and a `site` or a record
  by `id` that is not there `not_found`, each naming its key. A refusal of the door keeps its
  table (`{:invalid, sentence, table}`), so a script branches on the code and the key. Pure: no
  query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.Strict

  @most 20

  @not_there gettext_noop(
               "No record of this id is here, or it is not yours to see. Read the records first and use an id they answer."
             )
  @unexpected gettext_noop(
                "The tool failed with an error in its own code, not in what you sent; the server log names it by the id {$id}. Try again without the fields it computes, or tell a person."
              )
  @forbidden gettext_noop(
               "The person this runs as may not do this. Sent again it is refused again: tell a person what you need."
             )
  @because "forbidden because: "
  @no_tool gettext_noop(
             "No tool of this name is open to you here: the name is wrong, or this site, this key or its person's permissions leave it out. Don't guess names: find_tools answers the ones you have."
           )
  @no_id gettext_noop(
           "{$field} is not an id of this tool's records. Send the id as a read of them answers it."
         )

  @typedoc "One error of the table."
  @type entry :: %{required(String.t()) => term()}

  @typedoc "The error table."
  @type t :: %{required(String.t()) => String.t() | [entry()]}

  @doc "The sentence of a record the action did not find: none of this id is here for the caller."
  @spec not_there() :: String.t()
  def not_there, do: said(@not_there)

  @doc "The sentence of a call the action's policies refuse, when they do not say why."
  @spec not_yours() :: String.t()
  def not_yours, do: said(@forbidden)

  @doc "The sentence of a tool that is not there for the caller, and what to do instead."
  @spec no_tool() :: String.t()
  def no_tool, do: said(@no_tool)

  @doc "The sentence of an id that is no id of the tool's records, sent as `field`."
  @spec no_id(String.t()) :: String.t()
  def no_id(field), do: plain("default", @no_id, field: field)

  @doc """
  The word of a refusal of the door (`t:MishkaAutomation.Hub.Call.refusal/0`), as a script's list of
  its calls and the call log name it.

      iex> MishkaAutomation.Hub.Error.code({:too_many_waiting, "20 questions wait already."})
      "too_many_waiting"
      iex> MishkaAutomation.Hub.Error.code(:not_found)
      "not_found"
  """
  @spec code(MishkaAutomation.Hub.Call.refusal()) :: String.t()
  def code(reason) when is_atom(reason), do: Atom.to_string(reason)
  def code(reason) when is_tuple(reason), do: reason |> elem(0) |> Atom.to_string()

  @doc "The error table of a door answer that did not run, see the moduledoc."
  @spec of({:refused, term()} | {:failed, String.t() | map()}) :: t()
  def of({:failed, %{"class" => class, "errors" => errors} = table})
      when is_binary(class) and is_list(errors),
      do: table

  def of({:failed, text}) when is_binary(text), do: failed(text)

  def of({:refused, :not_found}),
    do:
      table("not_found", [
        entry("not_found", said(@no_tool))
      ])

  def of({:refused, :call_not_found}),
    do:
      table("not_found", [
        entry("call_not_found", said(gettext_noop("No call of this id is yours here.")))
      ])

  def of({:refused, {:slow_down, ms}}),
    do:
      table("forbidden", [
        "slow_down"
        |> entry(said(gettext_noop("Too many calls this minute. Wait and try again.")))
        |> Map.put("wait_ms", ms)
      ])

  def of({:refused, {:person, line}}), do: table("forbidden", [entry("person", line)])
  def of({:refused, {:never, sentence}}), do: table("forbidden", [entry("never", sentence)])
  def of({:refused, {:blocked, sentence}}), do: table("forbidden", [entry("blocked", sentence)])
  def of({:refused, {:rejected, sentence}}), do: table("forbidden", [entry("rejected", sentence)])
  def of({:refused, {:check, sentence}}), do: table("forbidden", [entry("check", sentence)])

  def of({:refused, {:not_waiting, sentence}}),
    do: table("forbidden", [entry("not_waiting", sentence)])

  def of({:refused, {:lapsed, sentence}}), do: table("forbidden", [entry("lapsed", sentence)])
  def of({:refused, {:paused, sentence}}), do: table("forbidden", [entry("paused", sentence)])

  def of({:refused, {:too_many_waiting, sentence}}),
    do: table("forbidden", [entry("too_many_waiting", sentence)])

  def of({:refused, {:changed, sentence}}), do: table("forbidden", [entry("changed", sentence)])

  def of({:refused, {:uncertain, sentence}}),
    do: table("forbidden", [entry("uncertain", sentence)])

  def of({:refused, :site}),
    do:
      table("forbidden", [
        entry(
          "site",
          said(gettext_noop("Only a master names a site. Leave site out: you act on this site.")),
          ["site"]
        )
      ])

  def of({:refused, {:invalid, _sentence, %{"class" => _class, "errors" => _errors} = table}}),
    do: table

  def of({:refused, {:invalid, sentence}}),
    do: table("invalid", [entry("invalid_input", sentence)])

  def of({:refused, reason}) when is_atom(reason),
    do: table("forbidden", [entry(Atom.to_string(reason), said(not_run(reason)))])

  defp not_run(:rejected), do: gettext_noop("A person said no, so the call was not run.")
  defp not_run(:expired), do: gettext_noop("Nobody answered in time, so the call was not run.")

  defp not_run(:taken_back),
    do: gettext_noop("The question was taken back, so the call was not run.")

  defp not_run(:server_removed),
    do: gettext_noop("The server of this tool was removed, so the call can't happen any more.")

  defp not_run(:person_gone),
    do:
      gettext_noop(
        "The person you acted for could no longer use the hub, so the call was not run. Ask again if you still need it."
      )

  defp not_run(:client_gone),
    do:
      gettext_noop(
        "The key you asked with had ended, so the call was not run. Ask again if you still need it."
      )

  defp not_run(:window_closed),
    do: gettext_noop("The window that asked was closed, so the call was not run.")

  defp not_run(_reason), do: gettext_noop("The call was not run.")

  @doc """
  The error table of an action's own failure, Ash AI's `text` (see the moduledoc):

      Error.failed("title: is required")
      #=> %{"class" => "invalid",
      #     "errors" => [%{"code" => "required", "fields" => ["title"], "message" => "Title is required."}]}
  """
  @spec failed(String.t()) :: t()
  def failed(text) when is_binary(text) do
    errors =
      text
      |> String.split("\n", trim: true)
      |> Enum.take(@most)
      |> Enum.map(&line/1)

    case errors do
      [] -> table("unknown", [entry("failed", said(gettext_noop("The tool could not run.")))])
      errors -> table(class(errors), errors)
    end
  end

  @doc """
  The line of a failure whose policy says why, for `failed/1`: code `forbidden`, with that sentence.
  """
  @spec because(String.t()) :: String.t()
  def because(sentence), do: @because <> sentence

  @doc "The sentence a refusing policy of `error` gives itself (its `error_message`), or nil."
  @spec own_words(term()) :: String.t() | nil
  def own_words(%{custom_message: sentence}) when is_binary(sentence) and sentence != "",
    do: sentence

  def own_words(%{errors: errors}) when is_list(errors), do: Enum.find_value(errors, &own_words/1)
  def own_words(_error), do: nil

  defp line(@because <> sentence), do: entry("forbidden", sentence(sentence))

  defp line(line) do
    with nil <- Regex.run(~r/^Missing required \w+ argument: ([A-Za-z0-9_]+)$/, line),
         nil <- Regex.run(~r/^Invalid value for identity argument ([A-Za-z0-9_]+)/, line),
         nil <- Regex.run(~r/^([A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*): (.+)$/s, line) do
      line |> code(:none) |> unfielded(line)
    else
      ["Missing" <> _rest, field] ->
        fielded("required", field, "is required")

      [_line, field] ->
        entry("invalid_input", no_id(field), [field])

      [_line, field, message] ->
        message
        |> code(:field)
        |> fielded(field, message)
    end
  end

  defp fielded("not_found", field, _message),
    do: entry("not_found", not_there(), [field])

  defp fielded("unknown", field, message), do: entry("unknown", unexpected(message), [field])

  # A `filter` or a `sort` of a read that names what it does not take: Ash AI's line, with the
  # sentence the door adds after it (`MishkaAutomation.Hub.Tool.takes/2`).
  defp fielded("unknown_field" = code, field, "no such field: " <> said) do
    [name, more] = parted(said)

    message =
      case String.split(field, ".") do
        [option, _name | _deeper] when option in ["filter", "sort"] ->
          plain(
            "default",
            gettext_noop("{$option} names {$unknown}, which this tool does not take."),
            option: option,
            unknown: name
          )

        _other ->
          plain("default", gettext_noop("There is no field {$name}."), name: name)
      end

    entry(code, message <> more, [field])
  end

  defp fielded("no_such_filter_predicate" = code, field, "no such filter predicate: " <> said) do
    [operator, more] = parted(said)

    message =
      plain("default", gettext_noop("A filter does not take {$operator}."),
        operator: String.trim(operator, "\"")
      )

    entry(code, message <> more, [field])
  end

  # Ash's own words go on from the field ("is required"); a whole sentence of a tool stands alone,
  # its field beside it.
  defp fielded(code, field, message) do
    said =
      if message =~ ~r/\A\p{Lu}.*[.?!]\z/su,
        do: message,
        else: said_field(field) <> " " <> message

    entry(code, sentence(said), [field])
  end

  # What Ash AI named, and the sentences the door said after it, each with a space before it.
  defp parted(said) do
    case String.split(said, ". ", parts: 2) do
      [name, more] -> [name, " " <> more]
      [name] -> [String.trim_trailing(name, "."), ""]
    end
  end

  defp unfielded("not_found", _line), do: entry("not_found", not_there())
  defp unfielded("unknown", line), do: entry("unknown", unexpected(line))
  defp unfielded("forbidden", _line), do: entry("forbidden", said(@forbidden))
  defp unfielded(code, line), do: entry(code, sentence(line))

  # Ash AI's words for each Ash error (`AshAi.ToToolError`), by the code `AshLua.Error` gives it,
  # and `stale` for a write over a draft someone saved since (`workflows.draft`'s `stamp`, ADR 0031).
  @codes [
    {"is required", "required"},
    {"could not be found", "not_found"},
    {"forbidden", "forbidden"},
    {"no such input", "no_such_input"},
    {"no such field", "unknown_field"},
    {"no such filter predicate", "no_such_filter_predicate"},
    {"invalid filter value", "invalid_filter_value"},
    {"cannot be referenced in filters", "invalid_filter_reference"},
    {"invalid primary key", "invalid_primary_key"},
    {"invalid keyset", "invalid_keyset"},
    {"invalid query", "invalid_query"},
    {"is stale", "stale"},
    {"unexpected error occurred", "unknown"}
  ]

  defp code(message, kind) do
    case Enum.find(@codes, fn {words, _code} -> String.contains?(message, words) end) do
      {_words, code} -> code
      nil when kind == :field -> "invalid_attribute"
      nil -> "failed"
    end
  end

  defp class(errors) do
    codes = MapSet.new(errors, & &1["code"])

    cond do
      "unknown" in codes or "failed" in codes -> "unknown"
      "not_found" in codes -> "not_found"
      "forbidden" in codes -> "forbidden"
      true -> "invalid"
    end
  end

  # One sentence: its first letter big and a full stop, at most 500 letters.
  defp sentence(text) do
    {first, rest} = text |> String.trim() |> String.slice(0, 500) |> String.split_at(1)
    ending = if String.ends_with?(rest, [".", "?", "!", ")"]), do: "", else: "."
    String.upcase(first) <> rest <> ending
  end

  # An error of the tool's own code: what the agent may do, and the id the server log names.
  defp unexpected(text) do
    case Regex.run(~r/error id: ([0-9A-Za-z-]+)/, text) do
      [_text, id] -> plain("default", @unexpected, id: id)
      nil -> sentence(text)
    end
  end

  defp said_field(field), do: String.replace(field, "_", " ")

  @doc """
  The error table of the door's own input that guarded_struct refused with `errors`, built with
  `shape` and named under `where` (`MishkaAutomation.Hub.Strict.errors/3`): class `invalid`.
  """
  @spec input(module() | nil, [map()], String.t()) :: t()
  def input(shape, errors, where \\ "") do
    entries =
      for {code, fields, message} <- Strict.errors(shape, errors, where),
          do: entry(code, message, fields)

    table("invalid", entries)
  end

  @doc """
  guarded_struct's `errors` of a request built with `shape` as the door refuses them:
  `{:invalid, kind, table}`, the kind what it did wrong (`MishkaAutomation.Hub.Strict.kind/2`)
  and the table `input/3` builds.
  """
  @spec refusal(module() | nil, [map()]) :: {:invalid, Strict.kind(), t()}
  def refusal(shape, errors), do: {:invalid, Strict.kind(shape, errors), input(shape, errors)}

  @doc """
  The error table of one argument the door refused: its `code`, the `sentence` a person reads
  and the `fields` it is about, class `invalid`.

      Error.invalid("unknown_key", "status was sent beside input. …", ["status"])
      #=> %{"class" => "invalid",
      #     "errors" => [%{"code" => "unknown_key", "fields" => ["status"], "message" => "status was sent …"}]}
  """
  @spec invalid(String.t(), String.t(), [String.t()]) :: t()
  def invalid(code, sentence, fields), do: invalid([{code, sentence, fields}])

  @doc "`invalid/3` for more than one refused argument, in the order they are said."
  @spec invalid([{String.t(), String.t(), [String.t()]}]) :: t()
  def invalid(refused),
    do:
      table(
        "invalid",
        for({code, sentence, fields} <- refused, do: entry(code, sentence, fields))
      )

  @doc "The error table as an agent reads it: its JSON, the text of a tool error."
  @spec text(t()) :: String.t()
  def text(table), do: JSON.encode!(table)

  @doc "The sentences of the error table, joined: what a person reads of it."
  @spec sentence_of(t()) :: String.t()
  def sentence_of(%{"errors" => errors}), do: Enum.map_join(errors, " ", & &1["message"])

  defp table(class, errors), do: %{"class" => class, "errors" => errors}

  defp entry(code, message, fields \\ []),
    do: %{"code" => code, "fields" => fields, "message" => message}

  defp said(msgid), do: plain("default", msgid, [])
end
