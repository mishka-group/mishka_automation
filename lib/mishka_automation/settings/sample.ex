# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Sample do
  @moduledoc """
  What the Settings page (#31) and its Provider page draw for the AI parts, which stay samples
  until the AI stage: model providers, their models and the jobs that pick a model, the coding
  agents' machines, a provider's numbers. Chat platforms, plugins and the hooks around a step are
  never samples: they are what mishka_installer holds (`MishkaAutomation.Settings.Channels`,
  `MishkaAutomation.Settings.Installed`, `MishkaAutomation.Settings.Pipeline`).

  Each function is a stand-in with a `# TODO:` that says what it waits for; `TODO.md`'s
  "## Settings" lists them. What a person sets on top of them (a job's model, a provider turned
  off) is kept per site in the core's settings
  (`MishkaAutomation.Settings.StandIns`), so the pages work as they will once the plugins read it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc "A tile's colour in the design: lavender, green, blue, amber, rose or neutral."
  @type tone :: :l | :g | :b | :a | :r | :n

  ## Models and providers

  @doc """
  The model providers of a site: `id`, `name`, `letter`, `tone`, `on?`, what it `needs` when it is
  not on (`:key` or `:address`), its `address`, the `connection` name of its key, its models
  (`id`, `name`, `good`, `jobs`, `price` in and out for 1M tokens, `calls`), `spend` and `cap`
  this month, `calls` today, `refused` this week and `cache` hits.
  """
  # TODO: read the providers from the AI plugin's `automation:models` event once it exists
  @spec providers() :: [map()]
  def providers do
    [
      %{
        id: "anthropic",
        name: "Anthropic",
        letter: "A",
        tone: :a,
        on?: true,
        needs: nil,
        default?: true,
        address: "api.anthropic.com",
        connection: "Anthropic key",
        spend: "$271.65",
        cap: "$298.60",
        calls: 14_194,
        refused: 3,
        cache: "71%",
        models: [
          model(
            "claude-fable-5-2",
            "Claude Fable 5.2",
            gettext("The hardest work"),
            "15",
            "75",
            96
          ),
          model(
            "claude-opus-5-5",
            "Claude Opus 5.5",
            gettext("Strong and careful"),
            "5",
            "25",
            1844
          ),
          model(
            "claude-sonnet-5-5",
            "Claude Sonnet 5.5",
            gettext("Good writing at a fair price"),
            "3",
            "15",
            2311
          ),
          model("claude-haiku-5-5", "Claude Haiku 5.5", gettext("Fast and cheap"), "1", "5", 9880)
        ]
      },
      %{
        id: "openai",
        name: "OpenAI",
        letter: "O",
        tone: :g,
        on?: true,
        needs: nil,
        default?: false,
        address: "api.openai.com",
        connection: "OpenAI key",
        spend: "$26.70",
        cap: "$50.00",
        calls: 212,
        refused: 0,
        cache: "38%",
        models: [
          model(
            "openai-large",
            gettext("GPT, the large model"),
            gettext("A second opinion"),
            "2.5",
            "10",
            64
          ),
          model(
            "openai-small",
            gettext("GPT, the small model"),
            gettext("Cheap bulk work"),
            "0.25",
            "1",
            148
          )
        ]
      },
      %{
        id: "google",
        name: "Google",
        letter: "G",
        tone: :b,
        on?: false,
        needs: :key,
        default?: false,
        address: "generativelanguage.googleapis.com",
        connection: nil,
        spend: "$0.00",
        cap: "$0.00",
        calls: 0,
        refused: 0,
        cache: "n/a",
        models: []
      },
      %{
        id: "local",
        name: gettext("A model on your server"),
        letter: "L",
        tone: :n,
        on?: false,
        needs: :address,
        default?: false,
        address: nil,
        connection: nil,
        spend: "$0.00",
        cap: "$0.00",
        calls: 0,
        refused: 0,
        cache: "n/a",
        models: []
      }
    ]
  end

  defp model(id, name, good, price_in, price_out, calls),
    do: %{id: id, name: name, good: good, price_in: price_in, price_out: price_out, calls: calls}

  @doc "The provider `id`, or nil."
  @spec provider(String.t()) :: map() | nil
  def provider(id), do: Enum.find(providers(), &(&1.id == id))

  @doc "A provider's line under its name on its card: its models, or what it still needs."
  @spec provider_sub(map()) :: String.t()
  def provider_sub(%{on?: false, needs: :key}), do: gettext("no key yet")
  def provider_sub(%{on?: false}), do: gettext("no address yet")

  def provider_sub(%{models: models, default?: default?}) do
    count =
      gettext(".input {$count :number}\n.match $count\none {{1 model}}\n* {{{$count} models}}",
        count: length(models)
      )

    if default?, do: gettext("{$models} · the default", models: count), else: count
  end

  @doc "Every model a job may pick: the models of the providers that are on."
  @spec models() :: [String.t()]
  def models, do: for(%{on?: true, models: models} <- providers(), %{id: id} <- models, do: id)

  @doc """
  The jobs a step names instead of a model: `id`, `name`, `sub`, `icon`, `tone`, and what the
  engine ships with: `model`, `effort` (1 low to 4 max), `fallback` (a model or `"stop"`), and
  `calls` today.
  """
  # TODO: the AI plugin reads a step's job and its model, effort and fallback from these
  @spec jobs() :: [map()]
  def jobs do
    [
      job(
        id: "default",
        name: gettext("Default"),
        sub: gettext("any AI step that does not choose"),
        icon: "spark",
        tone: :l,
        model: "claude-opus-5-5",
        effort: 2,
        fallback: "claude-sonnet-5-5",
        calls: 1204
      ),
      job(
        id: "fast",
        name: gettext("Fast and cheap"),
        sub: gettext("classify, extract, route"),
        icon: "bolt",
        tone: :g,
        model: "claude-haiku-5-5",
        effort: 1,
        fallback: "claude-sonnet-5-5",
        calls: 9880
      ),
      job(
        id: "writing",
        name: gettext("Writing"),
        sub: gettext("drafts and replies"),
        icon: "edit",
        tone: :a,
        model: "claude-sonnet-5-5",
        effort: 2,
        fallback: "claude-opus-5-5",
        calls: 2311
      ),
      job(
        id: "hard",
        name: gettext("Hardest work"),
        sub: gettext("planning and long agent steps"),
        icon: "trend",
        tone: :b,
        model: "claude-fable-5-2",
        effort: 3,
        fallback: "claude-opus-5-5",
        calls: 96
      ),
      job(
        id: "judge",
        name: gettext("Judge"),
        sub: gettext("must differ from the writer"),
        icon: "beaker",
        tone: :r,
        model: "claude-opus-5-5",
        effort: 2,
        fallback: "stop",
        calls: 640
      )
    ]
  end

  defp job(fields), do: Map.new(fields)

  @doc "The words of an effort, 1 to 4."
  @spec effort(1..4) :: String.t()
  def effort(1), do: gettext("low")
  def effort(2), do: gettext("medium")
  def effort(3), do: gettext("high")
  def effort(4), do: gettext("max")

  @doc """
  The notes under the jobs: `title`, `ok?` (green), what it means and its rows, opened in a
  drawer.
  """
  # TODO: read the conformance test, the cache hits and the refusals from the AI plugin's usage rows
  @spec model_facts() :: [map()]
  def model_facts do
    [
      %{
        title: gettext("Conformance test passed 11 Nov"),
        ok?: true,
        text:
          gettext(
            "Before a model may do a job, the plugin runs a fixed set of calls against it: typed output, tool calls, a long input, a refusal."
          ),
        rows: [
          {gettext("Last run"), gettext("11 Nov, all 14 calls passed")},
          {gettext("Runs again"), gettext("When a model or the plugin changes")}
        ]
      },
      %{
        title: gettext("Prompt cache hits 71%"),
        ok?: true,
        text:
          gettext(
            "The start of a prompt that repeats is read from the cache of the provider. It lowers the cost and the wait."
          ),
        rows: [
          {gettext("This week"), gettext("71% of the input tokens came from the cache")},
          {gettext("Saved"), gettext("about $41 this month")}
        ]
      },
      %{
        title: gettext("Thinking: adaptive, set by effort"),
        ok?: false,
        text:
          gettext(
            "The effort of a job says how long the model may think. Low is fast and cheap, max is for the hardest work."
          ),
        rows: [{gettext("Set"), gettext("For each job, in the table above")}]
      },
      %{
        title: gettext("Typed output through the output format"),
        ok?: false,
        text:
          gettext(
            "A step that needs fields gets them as typed data from the provider, not as text that must be parsed."
          ),
        rows: [{gettext("Used by"), gettext("Every Extract, Classify and Judge step")}]
      },
      %{
        title: gettext("Tool search above 20 tools"),
        ok?: false,
        text:
          gettext(
            "An agent step with many tools does not get the whole list. It searches for a tool by what it needs."
          ),
        rows: [
          {gettext("Starts at"), gettext(~s(20 tools, set in the plugin "MCP hub and CMS tools"))}
        ]
      },
      %{
        title: gettext("3 refusals this week, all fell back"),
        ok?: false,
        text:
          gettext(
            ~s(When a model refuses or fails, the step tries the fallback of its job once. A judge has no fallback: it stops as "unknown".)
          ),
        rows: [
          {gettext("Refusals this week"), gettext("3, all on the job Default")},
          {gettext("Fell back to"), gettext("claude-sonnet-5-5, all 3 finished")}
        ]
      }
    ]
  end

  @doc "How many machines run a coding agent for the site, and how many of them are idle."
  # TODO: count the paired machines once the coding agents plugin exists
  @spec machines() :: %{connected: non_neg_integer(), idle: non_neg_integer()}
  def machines, do: %{connected: 1, idle: 1}
end
