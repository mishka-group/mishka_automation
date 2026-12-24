# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Check do
  @moduledoc """
  One check of what a coding agent hands in (#24): a module behind mishka_installer's event
  `"automation:coding:checks"` (the `:coding_checks` kind of `MishkaAutomation.Plugins`). Its command
  and its time are code, so a person picks checks and nobody types a command.

  It runs on the site's server runner, in a box, on a clean copy of the repository with the agent's
  commits applied (`MishkaAutomation.Coding.Checks.Work`). Its exit code is the answer: it passes or
  fails. It has no result when it could not say anything, and no result never counts as passed.

      defmodule Shop.Coding.Assets do
        use MishkaAutomation.Coding.Check,
          key: "assets",
          label: "Assets build",
          summary: "The front end still builds.",
          run: "mix assets.build",
          seconds: 600
      end

  ## Options

  A check may have options, each of a shape its `settings` name (`MishkaAutomation.Coding.Checks.Folder`).
  They reach its shell lines as variables, quoted, and never as a part of a line (`with_options/2`): `folder` is
  where it runs, and any other is read by its name, `"$most_kb"`.

  ## What it found

  `found/1` reads the lines the tool printed into places: the file, the line and what is wrong there. A
  check without it tells its lines and nothing more (`MishkaAutomation.Coding.Checks.Found.read/2`
  reads most of them).

  ## What switches it off

  Many tools pass over code under a comment such as `# sobelow_skip`. `skip?/2` knows such a line. One that the
  agent's change adds is found like a mistake, and the check does not pass
  (`MishkaAutomation.Coding.Checks.Skips`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :order, integer(),
      default: 100,
      derives: "validate(integer)",
      doc: "The small ones run and stand first."

    field :run, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=2000)",
      doc: "The shell line."

    field :shown, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc: "What a page calls the line, for one that is long."

    field :needs, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=2000])",
      doc:
        "A shell line that fails when the repository has no such tool: then the check has no result."

    field :seconds, integer(),
      default: 600,
      derives: "validate(integer, min_len=1, max_len=3600)",
      doc: "How long it may take."

    field :setup, list(String.t()),
      default: [],
      derives: "validate(list, max_len=5, each=[string, not_empty, max_len=2000])",
      doc: "Shell lines that run once before all checks; the same line of two checks runs once."

    field :pack, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc: "The pack it is in, such as `elixir`."

    field :profiles, list(atom()),
      default: [:light, :standard, :strict],
      derives: "validate(list, not_empty)",
      doc: "The profiles of its pack it is on in."

    field :kind, atom(),
      default: :verifier,
      derives: "validate(enum=Atom[rule::verifier])",
      doc: "Plain reading of the code, or something real that is run."

    field :security, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether what it finds takes two people to be marked as known."

    field :picked?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether it runs only for a task that names it: a task that names no check gets the others."

    field :proves?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether it also runs on the agent's first commit alone, where it must fail: the evidence that a failing test came first."

    callback :hint,
             [lines :: [String.t()]],
             String.t() | nil,
             optional: true,
             doc:
               "One sentence for the agent on how to mend what failed, for the last `lines` the check printed."

    callback :found,
             [lines :: [String.t()]],
             [found()],
             optional: true,
             doc: "The places the last `lines` name, in their order."

    callback :skip?,
             [file :: String.t(), line :: String.t()],
             boolean(),
             optional: true,
             doc: "Whether `line` of `file` switches the check off for some of the code."
  end

  @typedoc "A place a check found: the file, the line when the tool says it, and what is wrong there."
  @type found :: %{file: String.t(), line: pos_integer() | nil, said: String.t()}

  @doc """
  `check` with its shell lines as they run with `given`, the values of its options by name; those it is not
  given start as its `settings` say. Each value goes in as a quoted variable, so nothing in it is ever read
  as a command.
  """
  @spec with_options(t(), map()) :: {:ok, t()} | {:error, String.t()}
  def with_options(%{settings: nil} = check, _given), do: {:ok, check}

  def with_options(%{settings: settings} = check, given) do
    case settings.builder(given) do
      {:ok, options} ->
        {:ok, lines(check, Map.from_struct(options))}

      {:error, _errors} ->
        {:error, gettext("The options of the check {$name} do not fit it.", name: check.label)}
    end
  end

  @doc false
  def lines(check, options) do
    line = &line(&1, options)

    %{
      check
      | run: line.(check.run),
        needs: check.needs && line.(check.needs),
        setup: Enum.map(check.setup, line)
    }
  end

  defp line(line, options) do
    options = Map.reject(options, &(&1 in [folder: ".", folder: nil]))
    set = Enum.map(Enum.sort(options), fn {name, value} -> "#{name}=#{quoted(value)}" end)
    go = if is_map_key(options, :folder), do: ["cd -- \"$folder\" || exit 1"], else: []

    Enum.join(set ++ go ++ [line], "\n")
  end

  defp quoted(value), do: "'" <> String.replace(to_string(value), "'", "'\\''") <> "'"
end
