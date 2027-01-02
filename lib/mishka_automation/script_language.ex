# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptLanguage do
  @moduledoc """
  A language a workflow's code is written in (#127): the expression of a Choose a path step, a
  loop that goes round while an expression is true (`MishkaAutomation.PipeKind.ScriptLoop`) and a
  group's Done when (`MishkaAutomation.JoinRule.Script`), and the code of a script step. The
  core's is `lua` (`MishkaAutomation.ScriptLanguage.Lua`); an extension adds its own on
  `"automation:script_languages"` (`MishkaAutomation.Plugins`):

      defmodule MyExtension.ScriptLanguage.Python do
        use MishkaAutomation.ScriptLanguage,
          key: "my_extension.python",
          label: "Python",
          summary: "Runs a Python script on a worker with a time and a memory limit.",
          editor: "python",
          isolation: :worker_node,
          permissions: ~w(admin:dashboard:automation:script_python admin:api:automation:script_python)

        @impl true
        def check(code), do: if(code in [nil, ""], do: {:error, :empty}, else: :ok)

        @impl true
        def run(code, ctx), do: MyExtension.Worker.run(code, ctx)
      end

  The values are checked when the language compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  ## What a language says about itself

    * `editor`: the code box's highlighting.
    * `isolation`: where its code runs. `:in_vm` in the CMS's own VM, as Lua does, with nothing
      native; `:worker_node` on another node with nothing to steal; `:os_process` in a process of
      the system. The Audit says it.
    * `permissions`: the two whole permission names that let a person write it, the dashboard's
      and then its API twin, `admin:dashboard:automation:<part>` and `admin:api:automation:<part>`
      with the same last part (Lua's is `script`). Whole names, so the CMS's permission check
      finds each one in the code. `MishkaAutomation.Resources.Validations.ScriptWriter` reads
      them, and `MishkaAutomation.Provision` creates them.
    * `on_by_default`: whether a site may write it before a master turns it on for that site.
      Only Lua is (`MishkaAutomation.ScriptLanguages.on?/2`).
    * `longest`: the most characters of one expression.

  ## What it does

  `check/1` says whether a piece of code may run at all (the Audit and the forms ask it), before
  anything runs. A language that runs in the VM and answers in a few milliseconds implements
  `expression/3`, and only such a language is offered for a condition, a loop or a Done when:
  a Done when runs under the group gate's row lock (`MishkaAutomation.JoinRule`). `run/2` runs a
  script step's code with the same result (`%{result:, log:}`) and failure
  (`%{reason:, limit:, message:}`) shapes as `MishkaAutomation.Script`, so the step, the journal
  and the telemetry read every language alike. `refused_calls/1` and `unknown_names/2` let the
  Audit name a call the language refuses and a name the place does not hand, before it runs.
  `path/1` writes a value's path the language's own way for the code box's help.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "Why a piece of code cannot run at all: empty, too long, or not one expression."
  @type unfit :: :empty | :too_long | :unreadable

  @typedoc "The names an expression reads and their values, in order: `[{name, value}]`."
  @type globals :: [{atom() | String.t(), term()}]

  @typedoc "A call in a piece of code that it may not make, the line it is on and why."
  @type refused_call :: %{call: String.t(), line: pos_integer() | nil, kind: atom()}

  guardedstruct do
    field :editor, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "The code box's highlighting."

    field :isolation, atom(),
      enforce: true,
      derives: "validate(enum=Atom[in_vm::worker_node::os_process])",
      doc: "Where its code runs: in the CMS's VM, on a worker node, or in an OS process."

    field :permissions, list(String.t()),
      enforce: true,
      validator: {__MODULE__, :permission_pair},
      doc: "The dashboard's and the API's permission names that let a person write it."

    field :on_by_default, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a site may write it before a master turns it on for that site."

    field :longest, integer(),
      default: 500,
      derives: "validate(integer, min_len=1)",
      doc: "The most characters of one expression."

    callback :check, [code :: String.t() | nil], :ok | {:error, unfit()},
      doc: "Whether `code` may run at all: `:ok`, or why not. Nothing runs."

    callback :expression,
             [code :: String.t() | nil, globals :: globals(), limits :: map()],
             {:ok, boolean()} | {:error, unfit() | term()},
             optional: true,
             doc: """
             What `code` answers with `globals`: `{:ok, true}` only when it answers `true`,
             `{:ok, false}` for any other answer, `{:error, unfit}` for code `check/1` refuses and
             `{:error, reason}` when it raised, called what it may not or ran past its limits.
             Pure and fast: a Done when runs under the group gate's row lock.
             """

    callback :run, [code :: String.t(), ctx :: keyword()], {:ok, map()} | {:error, map()},
      optional: true,
      doc: """
      Runs a script step's code: `{:ok, %{result:, log:}}`, or `{:error, %{reason:, limit:,
      message:}}`, as `MishkaAutomation.Script.run/2` answers. `ctx` is that function's options.
      """

    callback :refused_calls, [code :: String.t()], {:ok, [refused_call()]} | :error,
      optional: true,
      doc:
        "The calls in `code` it may not make, each with its line; `:error` when it does not parse."

    callback :path, [path :: String.t()], String.t(),
      optional: true,
      doc: """
      A value's dotted path (`steps.fetch.output.items.0.name`, a list item by its number, counted
      from 0) as code in this language reads it, for the code box's help. Without it the dotted
      path is offered as it is.
      """

    callback :unknown_names,
             [code :: String.t(), known :: [String.t()]],
             {:ok, [%{name: String.t(), line: pos_integer() | nil}]} | :error,
             optional: true,
             doc: """
             The names `code` reads that its place does not hand (`known`) nor the language has,
             each once, in the order written; `:error` when it does not parse. A warning's guess.
             """
  end

  @doc false
  def permission_pair(name, [dashboard, api] = names) when is_binary(dashboard) do
    case Regex.match?(~r/^admin:dashboard:automation:[a-z][a-z0-9_]*$/, dashboard) and
           api == String.replace(dashboard, ":dashboard:", ":api:", global: false) do
      true -> {:ok, name, names}
      false -> permission_pair(name, nil)
    end
  end

  def permission_pair(name, _wrong),
    do: {:error, name, "is not the dashboard's and the API's name of one permission"}
end
