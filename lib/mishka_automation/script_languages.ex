# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptLanguages do
  @moduledoc """
  The script languages of a site (#127): which ones a person may write where, and the one door
  every expression runs through. The languages are the `:script_languages` plugin kind
  (`MishkaAutomation.ScriptLanguage`, `MishkaAutomation.Plugins`); Lua is the core's.

  A piece of code is kept with its language's key next to it (`language` in a Choose a path
  step's settings, on a loop's pipe and in a Done when's `join_options`); none is Lua, so every
  workflow written before languages were a kind reads as it did.

  ## Who may write a language, and where

    * **On for the site.** A language with `on_by_default` (Lua) is on everywhere. Any other is
      off until a master names the site in the master-only setting
      `automation.scripts.<key>.sites` (`sites_key/1`, picked by name on Automation's Settings
      page, Script languages, which a site never changes). `on?/2` reads it from the settings
      cache: no query.
    * **The permission.** Writing it takes the dashboard's name of its `permissions`, or its
      `admin:api` twin (`permissions/1`), on top of editing the workflow
      (`MishkaAutomation.Resources.Validations.ScriptWriter`).

  `choices/3` is what a form offers: the languages with an expression that are on for the site
  and that the person may write, plus the one a piece of code already keeps. A form shows the
  choice only when it holds more than one, so a site with Lua alone sees nothing new.

  ## Telemetry

    * `[:mishka_cms, :automation_script, :failed]` when an expression failed for a reason that is
      not its text (it raised, called what it may not or ran past a limit), with the measurement
      `:duration` and the metadata `:language`, `:place` (`:expression`), `:reason` and `:limit`
      (nil when the language does not say).
  """

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaCmsCore.Settings

  @default "lua"
  @failed [:mishka_cms, :automation_script, :failed]

  @doc "The key of the language a piece of code kept with no language is in: Lua."
  @spec default() :: String.t()
  def default, do: @default

  @doc "Every script language, after the kind's plugins had their say."
  @spec all() :: [module()]
  def all, do: Plugins.all(:script_languages)

  @doc "The language of `key`; nil or empty is Lua."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key) when key in [nil, ""], do: Plugins.fetch(:script_languages, @default)
  def fetch(key) when is_binary(key), do: Plugins.fetch(:script_languages, key)
  def fetch(_key), do: :error

  @doc "The key `key` stands for: itself, or Lua for nil and empty."
  @spec key(String.t() | nil) :: String.t()
  def key(key) when key in [nil, ""], do: @default
  def key(key), do: key

  @doc "The name a page shows for the language of `key`, or the key itself when none has it."
  @spec label(String.t() | nil) :: String.t()
  def label(key) do
    case fetch(key) do
      {:ok, language} -> language.info().label
      :error -> key(key)
    end
  end

  @doc """
  The code box's highlighting for the language of `key` (its `editor`); Lua's for nil, empty, or a
  key no language has, so a box always draws.
  """
  @spec editor(String.t() | nil) :: String.t()
  def editor(key) do
    case fetch(key) do
      {:ok, language} -> language.info().editor
      :error -> "lua"
    end
  end

  @doc "Whether `language` runs an expression (a condition, a loop, a Done when)."
  @spec expression?(module()) :: boolean()
  def expression?(language),
    do: Code.ensure_loaded?(language) and function_exported?(language, :expression, 3)

  @doc "The setting a master names the sites in that may write `language`."
  @spec sites_key(module()) :: String.t()
  def sites_key(language), do: "automation.scripts.#{Plugins.key(language)}.sites"

  @doc """
  Whether `site_id` may write `language`: always for one that is on by default, else only when a
  master named the site in `sites_key/1`. No site (a master on All sites) may write only those on
  by default. Read from the settings cache.
  """
  @spec on?(module(), String.t() | nil) :: boolean()
  def on?(language, site_id) do
    case Plugins.values(language).on_by_default do
      true -> true
      false -> is_binary(site_id) and site_id in List.wrap(Settings.get(sites_key(language), []))
    end
  end

  @doc "The permission names that let a person write `language`, the dashboard's and the API's."
  @spec permissions(module()) :: [String.t()]
  def permissions(language), do: Plugins.values(language).permissions

  @doc """
  The languages a form offers for an expression on `site_id` to `actor`, `{label, key}`: each with
  an expression, on for the site, that the actor may write (`writer?`, a function of the actor and
  a language). `kept`, the key a piece of code already keeps, stays among them.
  """
  @spec choices(String.t() | nil, (module() -> boolean()), String.t() | nil) :: [
          {String.t(), String.t()}
        ]
  def choices(site_id, writer?, kept \\ nil) do
    kept = key(kept)

    for language <- all(),
        expression?(language),
        key = Plugins.key(language),
        key == kept or (on?(language, site_id) and writer?.(language)),
        do: {language.info().label, key}
  end

  @doc """
  `choices/3` for `actor`: the languages a form offers them on `site_id`, each one they hold the
  permission of (`MishkaAutomation.Resources.Validations.ScriptWriter.writer?/3`).
  """
  @spec offered(String.t() | nil, map() | nil, String.t() | nil) :: [{String.t(), String.t()}]
  def offered(site_id, actor, kept \\ nil),
    do: choices(site_id, &ScriptWriter.writer?(actor, %{}, &1), kept)

  @doc "Whether `code` in the language of `key` may run at all: `:ok`, or why not."
  @spec check(String.t() | nil, String.t() | nil) ::
          :ok | {:error, MishkaAutomation.ScriptLanguage.unfit() | :unknown_language}
  def check(key, code) do
    case fetch(key) do
      {:ok, language} -> language.check(code)
      :error -> {:error, :unknown_language}
    end
  end

  @doc "The most characters of one expression in the language of `key`."
  @spec longest(String.t() | nil) :: pos_integer()
  def longest(key) do
    case fetch(key) do
      {:ok, language} -> Plugins.values(language).longest
      :error -> 500
    end
  end

  @doc """
  What `code`, an expression in the language of `key`, answers with `globals`
  (`MishkaAutomation.ScriptLanguage` `expression/3`): `{:ok, true}` only when it answers true.
  `{:error, :unknown_language}` for a language no plugin offers and `{:error, :no_expression}`
  for one that runs no expression. A failure that is not the text's own is told (see the
  moduledoc). `limits` is handed to the language as it is; each language has its own defaults.
  """
  @spec expression(
          String.t() | nil,
          String.t() | nil,
          MishkaAutomation.ScriptLanguage.globals(),
          map()
        ) :: {:ok, boolean()} | {:error, term()}
  def expression(key, code, globals, limits \\ %{}) do
    with {:ok, language} <- known(key),
         true <- expression?(language) || {:error, :no_expression} do
      started = System.monotonic_time()
      code |> language.expression(globals, limits) |> told(key(key), started)
    end
  end

  defp known(key) do
    case fetch(key) do
      {:ok, language} -> {:ok, language}
      :error -> {:error, :unknown_language}
    end
  end

  defp told({:error, reason} = failed, key, started)
       when reason not in [:empty, :too_long, :unreadable] do
    :telemetry.execute(@failed, %{duration: System.monotonic_time() - started}, %{
      language: key,
      place: :expression,
      reason: reason_of(reason),
      limit: limit_of(reason)
    })

    failed
  end

  defp told(answer, _key, _started), do: answer

  defp reason_of(%{reason: reason} = failure) when not is_exception(failure), do: reason
  defp reason_of(_exception), do: :script

  defp limit_of(%{limit: limit} = failure) when not is_exception(failure), do: limit
  defp limit_of(_exception), do: nil

  @doc """
  The dotted `path` of a value as code in the language of `key` reads it
  (`MishkaAutomation.ScriptLanguage` `path/1`); the dotted path itself for a language that does
  not say.
  """
  @spec path(String.t() | nil, String.t()) :: String.t()
  def path(key, path) do
    with {:ok, language} <- fetch(key),
         true <- Code.ensure_loaded?(language) and function_exported?(language, :path, 1) do
      language.path(path)
    else
      _none -> path
    end
  end

  @doc """
  The calls in `code`, in the language of `key`, it may not make; `{:ok, []}` for a language that
  cannot name them, `:error` when the code does not parse.
  """
  @spec refused_calls(String.t() | nil, String.t()) ::
          {:ok, [MishkaAutomation.ScriptLanguage.refused_call()]} | :error
  def refused_calls(key, code) do
    with {:ok, language} <- fetch(key),
         true <- function_exported?(language, :refused_calls, 1) do
      language.refused_calls(code)
    else
      _none -> {:ok, []}
    end
  end

  @doc """
  The names `code`, in the language of `key`, reads that its place does not hand (`known`);
  `{:ok, []}` for a language that cannot say, `:error` when the code does not parse.
  """
  @spec unknown_names(String.t() | nil, String.t(), [String.t()]) ::
          {:ok, [%{name: String.t(), line: pos_integer() | nil}]} | :error
  def unknown_names(key, code, known) do
    with {:ok, language} <- fetch(key),
         true <- function_exported?(language, :unknown_names, 2) do
      language.unknown_names(code, known)
    else
      _none -> {:ok, []}
    end
  end
end
