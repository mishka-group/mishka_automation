# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind do
  @moduledoc """
  What a pipe of the Builder is: always taken, taken when a condition holds, the success or the
  failure path of its group's last step, or a loop back. The pipe stores its kind's key
  (`MishkaAutomation.Workflow.Draft.Pipe` `kind`) and its tone, which only the kind writes; every
  kind compiles to the `on`, `condition`, `max_visits` and `at_cap` the engine already runs, so
  the engine never sees a kind.

  The core's are `always`, `condition`, `success`, `failure` and `loop`
  (`MishkaAutomation.PipeKinds`); an extension adds its own on `"automation:pipe_kinds"`
  (`MishkaAutomation.Plugins`), such as "Otherwise" or "On timeout", with one hook and one module.

  A kind may also say its own menu and History words (`make_words/0`, `made_words/0`), be a kind
  for a pipe that goes back as the loop is (`back?/0`), and offer the Pipe tab's outcome select
  (`outcomes/1`); `make_words/1`, `made_words/1`, `back?/1` and `outcomes/2` read them with the
  builder's defaults for a kind that leaves them out. Its tone is one of the four the workflow kind
  draws.

  `ctx` is what the Builder knows about the pipe where it stands:

    * `:back?`: the pipe goes back to a group a run already passed (a loop's place).
    * `:outcomes`: the outcomes of its group's last step, `"error"` among them.
    * `:failures`: those of them that mean it did not go well (`MishkaAutomation.StepType.failures/1`).
    * `:labels`: the words of each outcome, by its name, for a badge ("If approved").
    * `:step_ids`: the ids of the draft's steps, for a kind that reads a condition.
    * `:document`, `:site_id` and `:actor`, for a plugin kind that reads more.
  """

  @typedoc "The tone a pipe is drawn in: grey, green, red or the loop's amber."
  @type tone :: String.t()

  @typedoc "What the Builder knows about a pipe where it stands; see the moduledoc."
  @type ctx :: %{
          optional(:back?) => boolean(),
          optional(:outcomes) => [String.t()],
          optional(:failures) => [String.t()],
          optional(:labels) => %{String.t() => String.t()},
          optional(:step_ids) => [String.t()],
          optional(:document) => map(),
          optional(:site_id) => String.t() | nil,
          optional(:actor) => map() | nil
        }

  @typedoc "The pipe's fields a kind writes; a key left out is cleared."
  @type fields :: %{
          optional(:on) => String.t() | nil,
          optional(:condition) => map() | nil,
          optional(:max_visits) => pos_integer() | nil,
          optional(:at_cap) => String.t() | nil
        }

  @doc "Its key, unique among pipe kinds; an extension's starts with its own name and a dot."
  @callback key() :: String.t()
  @doc "The words of its place in the Pipe tab's switch, such as \"Failure path\"."
  @callback label() :: String.t()
  @doc "One sentence on when a run takes such a pipe."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own fields, drawn as the Pipe tab's form, or nil."
  @callback settings() :: module() | nil
  @doc "Its tone: `plain`, `ok`, `no` or `loop`."
  @callback tone() :: tone()
  @doc """
  The name of its icon (`MishkaAutomationWeb.Design.Icons`): a loop's badge, and an extension
  kind's, show it before the words; the others show the pipe's diamond.
  """
  @callback icon() :: String.t()

  @doc """
  Whether a pipe may be made this kind where it stands: a loop only for a pipe that goes back,
  the success and failure paths only when the group's last step has outcomes to choose from.
  """
  @callback offered?(pipe :: map(), ctx()) :: boolean()

  @doc """
  The fields the pipe takes as this kind, from the pipe as it is and the Pipe tab's `params`,
  starting from good defaults (the first good outcome, `error`, a condition the pipe already had);
  or the sentence that says why it cannot.
  """
  @callback apply(pipe :: map(), params :: map(), ctx()) :: {:ok, fields()} | {:error, String.t()}

  @doc "The words on the pipe's badge when it has no name of its own, or nil for none."
  @callback badge(pipe :: map(), ctx()) :: String.t() | nil

  @doc ~s(The right-press menu's words for making a pipe this kind: "Make it the failure path".)
  @callback make_words() :: String.t()

  @doc ~s(The History's words once a pipe was made this kind: "Made it the failure path".)
  @callback made_words() :: String.t()

  @doc """
  Whether it is a kind for a pipe that goes back to a group a run already passed, as the loop is:
  such a kind is the only one offered for a pipe back, never for one forwards, and the right-press
  menu leaves it out (a pipe back is drawn with "Add a loop").
  """
  @callback back?() :: boolean()

  @doc """
  The outcomes the Pipe tab's "When the step before it ends" select offers for this kind where
  the pipe stands (`ctx`), as the success and the failure paths do; none hides the select.
  """
  @callback outcomes(ctx()) :: [String.t()]

  @optional_callbacks make_words: 0, made_words: 0, back?: 0, outcomes: 1

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc ~s(`kind`'s `make_words/0`, else "Make it: <its label>".)
  @spec make_words(module()) :: String.t()
  def make_words(kind),
    do: answer(kind, :make_words, [], fn -> gettext("Make it: %{kind}", kind: kind.label()) end)

  @doc ~s(`kind`'s `made_words/0`, else "Made it: <its label>".)
  @spec made_words(module()) :: String.t()
  def made_words(kind),
    do: answer(kind, :made_words, [], fn -> gettext("Made it: %{kind}", kind: kind.label()) end)

  @doc "`kind`'s `back?/0`, else `false`."
  @spec back?(module()) :: boolean()
  def back?(kind), do: answer(kind, :back?, [], fn -> false end)

  @doc "`kind`'s `outcomes/1` for `ctx`, else none."
  @spec outcomes(module(), ctx()) :: [String.t()]
  def outcomes(kind, ctx), do: answer(kind, :outcomes, [ctx], fn -> [] end)

  defp answer(kind, function, args, default) do
    case Code.ensure_loaded?(kind) and function_exported?(kind, function, length(args)) do
      true -> apply(kind, function, args)
      false -> default.()
    end
  end
end
