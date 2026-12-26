# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PlainWords do
  @moduledoc """
  The words a person reads for a name the code uses: the key of a step type, the name of a tool, the
  pattern of a Never allowed rule, a CMS permission and the package of a plugin. Every page asks here.

  | the name | the words |
  | --- | --- |
  | `"http"`, a step type | the label its plugin gives it (`step_type/1`) |
  | `"blog:blog_post:publish"`, a tool | "Publish a blog post" (`tool/1`) |
  | `"blog:*:destroy"`, a rule's pattern | "Destroy: anything in Blog" (`rule/1`) |
  | `"admin:dashboard:automation:run"` | "Runs" (`permission/1`) |
  | `"mishka_blog"`, a package | "Blog" (`plugin/1`) |
  | `"fell_back"`, a value a step hands on | "The model it fell back from" (`value/1`) |

  A name nothing registers is made readable from its own parts, so a page never shows the code as a
  title. The code itself may stand small beside the words, or in a hint. What a person named (a skill, an
  MCP, an outside server's tool) stays as they wrote it. No query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, Tools}
  alias MishkaCmsCore.Install.Extensions

  @whole_cms ["*", "admin:*", "admin:dashboard:*", "admin:api:*"]

  @doc """
  The name of the step type `key`: the label of its plugin, else its key made readable.

      iex> MishkaAutomation.PlainWords.step_type("shop.refund_order")
      "Shop: refund order"
  """
  @spec step_type(String.t()) :: String.t()
  def step_type(key) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} -> module.info().label
      :error -> Tools.readable(key, nil)
    end
  end

  @doc "The name of the tool `name`, installed or not (`MishkaAutomation.Tools.name_of/1`)."
  @spec tool(String.t() | nil) :: String.t()
  defdelegate tool(name), to: Tools, as: :name_of

  @doc """
  What the pattern of a Never allowed rule holds for: one step type or tool by its name, or all that
  a `*` covers.

      iex> MishkaAutomation.PlainWords.rule("blog:*:destroy") |> MishkaCmsCore.Localized.unmark()
      "Destroy: anything in Blog"

      iex> MishkaAutomation.PlainWords.rule("deploy.*") |> MishkaCmsCore.Localized.unmark()
      "Everything in Deploy"

      iex> MishkaAutomation.PlainWords.rule("*:*:refund") |> MishkaCmsCore.Localized.unmark()
      "Refund: anything, in every extension"

      iex> MishkaAutomation.PlainWords.rule("blog:blog_post:*") |> MishkaCmsCore.Localized.unmark()
      "Everything done to blog post in Blog"
  """
  @spec rule(String.t()) :: String.t()
  def rule(pattern) do
    case String.contains?(pattern, "*") do
      true -> pattern |> String.split([":", "."]) |> covered()
      false -> one(pattern)
    end
  end

  # A pattern with no `*` names one step type, or one tool.
  defp one(name) do
    case Plugins.fetch(:step_types, name) do
      {:ok, module} -> module.info().label
      :error -> tool(name)
    end
  end

  defp covered(["*" | rest] = parts) do
    case {Enum.all?(rest, &(&1 == "*")), parts} do
      {true, _parts} -> gettext("Every step type and every tool")
      {false, ["*", "*", act]} -> anywhere(act)
      {false, _parts} -> loose(parts)
    end
  end

  defp covered([group, "*"]), do: whole(group)
  defp covered([app, "*", "*"]), do: whole(app)

  defp covered(["outside", server, "*"]),
    do: gettext("Every tool of the server {$server}", server: server)

  defp covered([app, "*", act] = parts) do
    case starred?([app, act]) do
      true -> loose(parts)
      false -> gettext("{$act}: anything in {$app}", act: sentence(act), app: plugin(app))
    end
  end

  defp covered([app, thing, "*"] = parts) do
    case starred?([app, thing]) do
      true ->
        loose(parts)

      false ->
        gettext("Everything done to {$thing} in {$app}", thing: spaced(thing), app: plugin(app))
    end
  end

  defp covered(parts), do: loose(parts)

  defp whole(group) do
    case starred?([group]) do
      true -> loose([group])
      false -> gettext("Everything in {$app}", app: plugin(group))
    end
  end

  defp anywhere(act) do
    case starred?([act]) do
      true -> loose([act])
      false -> gettext("{$act}: anything, in every extension", act: sentence(act))
    end
  end

  # A `*` inside a word: the parts it leaves, and "…" for what it stands for.
  defp loose(parts),
    do:
      gettext("Every name like {$parts}",
        parts: Enum.map_join(parts, ", ", &(&1 |> String.replace("*", "…") |> spaced()))
      )

  defp starred?(parts), do: Enum.any?(parts, &String.contains?(&1, "*"))

  @doc """
  What the CMS permission `name` opens: an area of Automation in its own words, another extension's
  read from its name. The dashboard's and the API's are one area.

      iex> MishkaAutomation.PlainWords.permission("admin:dashboard:automation:*")
      "All of Automation"

      iex> MishkaAutomation.PlainWords.permission("admin:dashboard:*")
      "The whole CMS"

      iex> MishkaAutomation.PlainWords.permission("admin:api:blog:blog_post")
      "Blog, blog post"
  """
  @spec permission(String.t()) :: String.t()
  def permission(name) when name in @whole_cms, do: gettext("The whole CMS")

  def permission(name) do
    case String.split(name, ":", trim: true) do
      ["admin", surface | [_ | _] = area] when surface in ["dashboard", "api"] -> area(area)
      other -> named(other)
    end
  end

  defp area(["automation"]), do: gettext("Open Automation")
  defp area(["automation", "*"]), do: gettext("All of Automation")
  defp area(["automation", "workflow"]), do: gettext("Workflows")
  defp area(["automation", "run"]), do: gettext("Runs")
  defp area(["automation", "decision"]), do: gettext("Decisions")
  defp area(["automation", "template"]), do: gettext("Templates")
  defp area(["automation", "library"]), do: gettext("Library")
  defp area(["automation", "project"]), do: gettext("Projects")
  defp area(["automation", "settings"]), do: gettext("Automation settings")
  defp area(["automation", "hub"]), do: gettext("MCP hub")
  defp area(["automation", "hub", "keys"]), do: gettext("MCP access keys")
  defp area(["automation", "hub", "manage"]), do: gettext("Manage the MCP hub")
  defp area(["automation", "knowledge"]), do: gettext("Knowledge")
  defp area(["automation", "knowledge", "write"]), do: gettext("Write notes in Knowledge")
  defp area(["automation", "knowledge", "memory"]), do: gettext("Manage memories")
  defp area(["automation", "knowledge", "share"]), do: gettext("Approve and share notes")
  defp area(["automation", "script"]), do: gettext("Write scripts")

  defp area(["automation", "script_" <> language]),
    do: gettext("Write {$language} scripts", language: language(language))

  defp area(["automation", "evals"]), do: gettext("Evals")
  defp area(["automation", "evals", "write"]), do: gettext("Change and run evals")
  defp area(["automation", "checks"]), do: gettext("Checks and learning")
  defp area(["automation", "bots"]), do: gettext("Bots")
  defp area(["automation", "bots", "write"]), do: gettext("Manage bots")
  defp area(["automation", "channels"]), do: gettext("Channels")
  defp area(["automation", "channels", "write"]), do: gettext("Manage channels")
  defp area(["automation", "agents"]), do: gettext("Coding agents")
  defp area(["automation", "agents", "write"]), do: gettext("Manage coding agents")
  defp area(area), do: named(area)

  defp language(key) do
    case Plugins.fetch(:script_languages, key) do
      {:ok, module} -> module.info().label
      :error -> sentence(key)
    end
  end

  defp named(parts) do
    case Enum.reject(parts, &(&1 == "*")) do
      [] -> gettext("The whole CMS")
      [app | rest] -> Enum.join([plugin(app) | Enum.map(rest, &spaced/1)], ", ")
    end
  end

  @doc """
  The name of the plugin a package brings, as Settings, Plugins says it.

      iex> MishkaAutomation.PlainWords.plugin("mishka_automation")
      "Automation"
  """
  @spec plugin(atom() | String.t()) :: String.t()
  def plugin(app), do: app |> to_string() |> String.replace("-", "_") |> Extensions.humanise()

  @doc """
  The words of one value a step type hands on, by its key: what an AI step says of its own call in
  its own words, any other key made readable.

      iex> MishkaAutomation.PlainWords.value("fell_back")
      "The model it fell back from"

      iex> MishkaAutomation.PlainWords.value("order_total")
      "Order total"
  """
  @spec value(String.t()) :: String.t()
  def value("fell_back"), do: gettext("The model it fell back from")
  def value("files_read"), do: gettext("The files it read")
  def value("model"), do: gettext("The model that answered")
  def value("usage"), do: gettext("What the call used")
  def value("card"), do: gettext("What its card shows")
  def value(key), do: sentence(key)

  defp sentence(word), do: word |> spaced() |> String.capitalize()
  defp spaced(word), do: String.replace(word, ["_", "-"], " ")
end
