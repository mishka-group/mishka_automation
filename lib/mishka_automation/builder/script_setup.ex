# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ScriptSetup do
  @moduledoc """
  The Setup of a Run a Lua script step (`MishkaAutomation.StepType.Script`): its code in the
  admin's code editor (the core UI adapter's CodeMirror over a textarea, `extra %{code: "lua"}`,
  completing what a script may call: `completions: :script`),
  its time limit and its memory limit, saved as you type (`MishkaAutomation.Builder.Typed`). The
  code takes the Inspector rail's whole width and the two limits share the line under it, as a
  step's Guard draws its timeout and tries.
  Under the code it names what a script may call: `input()`, `settings()`, `log(text)` and the
  Automation actions labelled for scripts (`MishkaAutomation.Script.manifest/0`).

  Saving a change of the code needs `admin:dashboard:automation:script`; the workflow's save
  refuses it otherwise (`MishkaAutomation.Resources.Validations.ScriptWriter`). For a person
  without it the code is read-only, and the time and memory limits stay theirs to change.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :script_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      groups do
        group :code do
          fields [:code]
        end

        group :limits do
          fields [:time_limit_ms, :memory_mb]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :code, :textarea do
          required true
          readonly &Typed.lua_read_only?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Code") end
            rows 12
            description &MishkaAutomation.Builder.ScriptSetup.api_words/1
            extra %{code: "lua", completions: :script}
          end
        end

        field :time_limit_ms, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Time limit") end
            suffix fn -> dgettext("mishka_gervaz", "ms") end
            description fn -> dgettext("mishka_gervaz", "Empty: the site's limit.") end
          end
        end

        field :memory_mb, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Memory limit") end
            suffix fn -> dgettext("mishka_gervaz", "MB") end
            description fn -> dgettext("mishka_gervaz", "Empty: the site's limit.") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  What a script may call, in words, under the code: Automation's own functions and the actions
  of the script surface by their Lua names, after `read_only_words/0` for a person who may not
  change it (`MishkaAutomation.Builder.Typed.lua_read_only?/1`).
  """
  @spec api_words(map()) :: String.t()
  def api_words(state) do
    actions =
      MishkaAutomation.Script.manifest().entrypoints
      |> Enum.map_join(", ", &AshLua.Surface.path_string/1)

    words =
      dgettext(
        "mishka_gervaz",
        "Read the run with input() and the step's settings with settings(), write a line with log(text), and call: {$actions}. Return the result the next step reads.",
        actions: actions
      )

    case Typed.lua_read_only?(state) do
      true -> read_only_words() <> " " <> words
      false -> words
    end
  end

  @doc "The line over a script a person without the script permission reads but may not change."
  @spec read_only_words() :: String.t()
  def read_only_words,
    do:
      dgettext(
        "mishka_gervaz",
        "You can read this script; changing it needs the script permission (admin:dashboard:automation:script)."
      )

  actions do
    defaults [:read]

    create :keep do
      accept [:code, :time_limit_ms, :memory_mb]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :code, :string, public?: true, constraints: [trim?: false, allow_empty?: true]
    attribute :time_limit_ms, :integer, public?: true
    attribute :memory_mb, :integer, public?: true
  end
end
