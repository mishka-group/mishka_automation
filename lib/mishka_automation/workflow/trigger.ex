# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Trigger do
  @moduledoc """
  How a workflow starts, one of the design's six ways (`MishkaAutomationWeb.Design.trigger_kind/1`),
  with the settings of that way. `builder/1` checks the type; `MishkaAutomation.Workflow.Definition`
  builds the settings with the module `settings_module/1` names.

  A workflow keeps a list of them (`triggers`); the first is its main start. `group` names the
  top-level group a run from this trigger starts in; the main one may leave it empty, which is the
  first top-level group (`MishkaAutomation.Workflow.Draft.start_group/1`). `entry` is the id of the
  step such a run begins at.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @types ~w(manual schedule webhook event chat signal)

  guardedstruct authorized_fields: true do
    field :type, String.t(),
      enforce: true,
      derives:
        "sanitize(trim, downcase) validate(enum=String[manual::schedule::webhook::event::chat::signal])"

    dynamic_field :settings, doc: "The settings of the type, built with `settings_module/1`."

    field :group, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc: "The key of the top-level group it starts in; the first one when empty."

    field :entry, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=120])",
      doc: "The id of the step a run from it begins at."
  end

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

  defp build_settings(module, settings), do: module.builder(settings || %{})

  defp error(message), do: %{field: :trigger, action: :main_validator, message: message}

  defmodule Schedule do
    @moduledoc "Starts on a cron line, read in a time zone this server knows."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true do
      field :cron, String.t(),
        enforce: true,
        derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)",
        validator: {__MODULE__, :cron}

      field :timezone, String.t(),
        default: "Etc/UTC",
        derives: "sanitize(trim) validate(string, max_len=64)",
        validator: {__MODULE__, :timezone}

      field :missed, String.t(),
        default: "once",
        derives: "sanitize(trim, downcase) validate(enum=String[once::skip::each])"
    end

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
    def timezone(name, value) when is_binary(value) do
      case DateTime.now(String.trim(value)) do
        {:ok, _now} -> {:ok, name, value}
        {:error, _reason} -> {:error, name, gettext("This server does not know that time zone.")}
      end
    end

    def timezone(name, _value),
      do: {:error, name, gettext("This server does not know that time zone.")}
  end

  defmodule Webhook do
    @moduledoc """
    Starts when a request reaches the trigger's own address. How the call is known to be real:
    `hmac_sha256`, a signature of the body made with the trigger's secret, in a header; `address`,
    the whole secret in the address; `none`, anyone with the address. The secret is kept sealed on
    the trigger's row (`MishkaAutomation.Trigger`), never in a definition.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :verify, String.t(),
        default: "hmac_sha256",
        derives: "sanitize(trim, downcase) validate(enum=String[hmac_sha256::address::none])"
    end
  end

  defmodule Event do
    @moduledoc """
    Starts on a CMS event, such as `blog:blog_post:after_publish`
    (`MishkaAutomation.Triggers.Events`), when `only_when` holds for the event's record
    (`MishkaAutomation.Triggers.OnlyWhen`, such as `language is "en"`); empty means always.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true do
      field :event, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(:[a-z0-9_]+)+$)"

      field :only_when, String.t(),
        derives: "sanitize(trim, squish) validate(optional=[string, max_len=200])",
        validator: {__MODULE__, :only_when}
    end

    @doc false
    def only_when(name, value) do
      case MishkaAutomation.Triggers.OnlyWhen.parse(value) do
        {:ok, _rule} ->
          {:ok, name, value}

        :error ->
          {:error, name, gettext(~s(Write a condition like language is "en", or leave it empty.))}
      end
    end
  end

  defmodule Chat do
    @moduledoc "Starts on a chat message in a channel, optionally only one that starts with some text."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :channel, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=120)"

      field :starts_with, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=120])"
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
