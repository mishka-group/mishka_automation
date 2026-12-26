# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Error.Raised do
  @moduledoc """
  An error of the code (an Ash error or any exception) as the sentence a person reads, and as one
  line in the server log.

  What Ash AI has words for (`AshAi.ToToolError`: a missing or refused value, a forbidden action, a
  record not found, …) is read as `MishkaAutomation.Hub.Error.failed/1` reads it: "Content must be
  present." Anything else is an error of the code itself, whose text may name modules and hold
  values, so it is said only with the id the log names. That goes for an exception raised in a step
  too, which `Jido.Exec` hands on with the module and the place it was raised in its `details`.

  The log gets one warning with `about` (what was run), each error's module and field, and for an
  error of the code its id and where it was raised, and never a value: not the message, which may
  quote one, and not the arguments of a call.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.Hub.Error

  @doc """
  What a person reads of `error`, which `about` ended with (a tool's name, `"a step"`), see the
  moduledoc.
  """
  @spec sentence(Exception.t(), String.t()) :: String.t()
  def sentence(error, about) do
    lines = lines(error, about)

    case Enum.find_value(lines, & &1.id) do
      nil ->
        lines |> Enum.map_join("\n", & &1.read) |> Error.failed() |> Error.sentence_of()

      id ->
        plain(
          "default",
          gettext_noop(
            "It stopped on an error in its own code. The server log names it by the id {$id}."
          ),
          id: id
        )
    end
  end

  @doc """
  What the engine refused, in the words of its own messages; an error without any is said as
  `sentence/2` says it.
  """
  @spec refusal(map(), String.t()) :: String.t()
  def refusal(%{errors: errors} = error, about) do
    case for(%{message: message} <- errors, is_binary(message), do: message) do
      [] -> sentence(error, about)
      said -> Enum.join(said, " ")
    end
  end

  @doc """
  What kinds of errors `errors` holds, for a log line: each error's module, or guarded_struct's
  rule, with its field, and never a value. Takes one error or a list, Ash's or guarded_struct's.
  """
  @spec kinds(term()) :: String.t()
  def kinds(errors) when is_list(errors), do: Enum.map_join(errors, "; ", &kinds/1)
  def kinds(%{errors: [_one | _more] = errors}), do: kinds(errors)
  def kinds(%{action: rule} = error) when not is_struct(error), do: about(rule, error)
  def kinds(%_module{} = error), do: named(error)
  def kinds(_other), do: "an unexpected error"

  defp lines(error, about) do
    lines = error |> each() |> Enum.map(&line/1)

    Logger.warning(
      "[mishka_automation] #{about} failed: " <> Enum.map_join(lines, "; ", & &1.logged)
    )

    lines
  end

  defp each(%{errors: [_one | _more] = errors}), do: Enum.flat_map(errors, &each/1)
  defp each(error), do: [error]

  # What is read and what is logged of one error, with the id of one that is of the code.
  defp line(error) do
    case AshAi.ToToolError.impl_for(error) do
      nil -> own(error)
      _words -> %{read: AshAi.Tool.Errors.format(error), logged: named(error), id: nil}
    end
  end

  defp own(error) do
    id = Ash.UUID.generate()

    %{
      read: "unexpected error occurred (error id: #{id})",
      logged: "error id #{id}, " <> named(error) <> raised_at(error),
      id: id
    }
  end

  defp named(error), do: error |> module() |> about(error)

  defp about(kind, error) do
    fields = List.wrap(Map.get(error, :fields) || Map.get(error, :field))
    Enum.map_join([kind | fields], " ", &to_string/1)
  end

  # Ash keeps an exception raised in an action as its text, "** (KeyError) key :x not found in …".
  defp module(%Ash.Error.Unknown.UnknownError{error: "** (" <> rest}),
    do: rest |> String.split(")", parts: 2) |> hd()

  defp module(%Ash.Error.Unknown.UnknownError{error: %module{}}), do: inspect(module)
  defp module(%{details: %{exception: module}}) when is_atom(module), do: inspect(module)
  defp module(%module{}), do: inspect(module)

  defp raised_at(%{stacktrace: %{stacktrace: [_frame | _more] = frames}}),
    do: "\n" <> (frames |> Enum.map(&unvalued/1) |> Exception.format_stacktrace())

  defp raised_at(_error), do: ""

  defp unvalued({module, function, arguments, location}) when is_list(arguments),
    do: {module, function, length(arguments), Keyword.take(location, [:file, :line])}

  defp unvalued({module, function, arity, location}),
    do: {module, function, arity, Keyword.take(location, [:file, :line])}

  defp unvalued({function, arguments, location}) when is_list(arguments),
    do: {function, length(arguments), Keyword.take(location, [:file, :line])}

  defp unvalued({function, arity, location}),
    do: {function, arity, Keyword.take(location, [:file, :line])}
end
