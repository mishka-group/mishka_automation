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
      #     "errors" => [%{"code" => "not_found", "fields" => [], "message" => "No tool of this name is open to you here."}]}

  `class` is one of `invalid` (the call sent what the tool does not take), `forbidden` (a rule, a
  check, a limit or the site keeps it), `not_found` (no tool or call of this name is the
  caller's) and `unknown` (the action itself failed). Each of `errors` has a stable `code`, the
  `fields` it is about and a `message` a person reads:

  | Door answer | `class` | `code` | `fields` |
  |---|---|---|---|
  | `:not_found`, `:call_not_found` | `not_found` | the reason | |
  | `{:slow_down, ms}` | `forbidden` | `slow_down`, with `wait_ms` | |
  | `{:person, line}`, `{:check, sentence}` | `forbidden` | `person`, `check` | |
  | `:site` | `forbidden` | `site` | `site` |
  | `:rejected`, `:expired` | `forbidden` | the reason | |
  | `{:invalid, sentence}` | `invalid` | `invalid_input` | |
  | `{:failed, sentence}` | `unknown` | `failed` | |
  | `{:failed, %{"class" => …, "errors" => …}}` | as it came | | |

  The door says an action's own failure as Ash AI's sentence today, so its code is `failed`; a
  door that hands on the action's own error table (`required`, `invalid_attribute`, … as
  `AshLua.Error` names them, #201) is answered as it came. Pure: no query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  @typedoc "One error of the table."
  @type entry :: %{required(String.t()) => term()}

  @typedoc "The error table."
  @type t :: %{required(String.t()) => String.t() | [entry()]}

  @doc "The error table of a door answer that did not run, see the moduledoc."
  @spec of({:refused, term()} | {:failed, String.t() | map()}) :: t()
  def of({:failed, %{"class" => class, "errors" => errors} = table})
      when is_binary(class) and is_list(errors),
      do: table

  def of({:failed, sentence}) when is_binary(sentence),
    do: table("unknown", [entry("failed", sentence)])

  def of({:refused, :not_found}),
    do:
      table("not_found", [
        entry("not_found", said(gettext_noop("No tool of this name is open to you here.")))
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
  def of({:refused, {:check, sentence}}), do: table("forbidden", [entry("check", sentence)])

  def of({:refused, :site}),
    do:
      table("forbidden", [
        entry(
          "site",
          said(gettext_noop("Only a master names a site. Leave site out: you act on this site.")),
          ["site"]
        )
      ])

  def of({:refused, {:invalid, sentence}}),
    do: table("invalid", [entry("invalid_input", sentence)])

  def of({:refused, reason}) when is_atom(reason),
    do:
      table("forbidden", [
        entry(Atom.to_string(reason), said(gettext_noop("The call was not run.")))
      ])

  defp table(class, errors), do: %{"class" => class, "errors" => errors}

  defp entry(code, message, fields \\ []),
    do: %{"code" => code, "fields" => fields, "message" => message}

  defp said(msgid), do: plain("default", msgid, [])
end
