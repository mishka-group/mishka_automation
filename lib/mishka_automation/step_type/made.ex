# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Made do
  @moduledoc """
  A `made` line (#156): one short sentence a step with an outside effect hands on in its output,
  under `"made"`, so a finished run says what it made under "What it produced"
  (`MishkaAutomationWeb.Run.Page.made/1`):

      %{"made" => [%{"text" => "A post was published", "detail" => "post 1342",
                     "link" => "/admin/blog/posts/1342"}]}

  `detail` and `link` are optional. A link is kept only when it is a path on the site itself (it
  starts with one `/`), so a value a run read never sends a person elsewhere.
  """

  @doc """
  One `made` line: `text`, and `detail` and `link` when given.

      iex> MishkaAutomation.StepType.Made.line("An email was sent to ana@example.org")
      %{"text" => "An email was sent to ana@example.org"}
      iex> MishkaAutomation.StepType.Made.line("A post was published", "post 7", "//evil.example")
      %{"text" => "A post was published", "detail" => "post 7"}
  """
  @spec line(String.t(), String.t() | nil, String.t() | nil) :: map()
  def line(text, detail \\ nil, link \\ nil) do
    %{"text" => text, "detail" => detail, "link" => local(link)}
    |> Map.reject(fn {_key, value} -> is_nil(value) or value == "" end)
  end

  @doc "`link` when it is a path on the site itself, else nil."
  @spec local(term()) :: String.t() | nil
  def local("/" <> rest = link) do
    case rest do
      "/" <> _other -> nil
      "\\" <> _other -> nil
      _path -> link
    end
  end

  def local(_link), do: nil
end
