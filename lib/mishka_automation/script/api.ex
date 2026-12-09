# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.Api do
  @moduledoc """
  Automation's own functions inside a Lua script (`MishkaAutomation.Script`), as globals:

    * `input()`: the run's data the step was given (`steps`, `input`, `trigger`), as a table. It
      is a copy: a script that changes it changes nothing of the run.
    * `settings()`: the step's settings, as a table (the code left out).
    * `log(text)`: writes one line to the step's log, which its output carries as `log`, as
      `print` does.

      local data = input()
      log("checking " .. data.input.address)
      return { ok = data.steps.fetch.output.status == 200 }

  Another extension adds its own module on `"automation:script_api"`: a `use Lua.API` module
  with `deflua` functions, in a scope of its own (`use Lua.API, scope: "my_extension"`).
  """

  use Lua.API

  alias MishkaAutomation.Script

  deflua input(), lua do
    lua |> Script.given() |> Map.fetch!(:input) |> encoded(lua)
  end

  deflua settings(), lua do
    lua |> Script.given() |> Map.fetch!(:settings) |> encoded(lua)
  end

  deflua log(text), lua do
    case Lua.call_function(lua, [:print], [line(text)]) do
      {:ok, _none, printed} -> {[], printed}
      {:error, _exception, _lua} -> {[], lua}
    end
  end

  defp encoded(data, lua) do
    {ref, lua} = Lua.encode!(lua, data)
    {[ref], lua}
  end

  defp line(text) when is_binary(text), do: text
  defp line(text) when is_number(text) or is_boolean(text), do: to_string(text)
  defp line(nil), do: "nil"
  defp line(_value), do: "<value>"
end
