# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Sample do
  @moduledoc """
  What the Settings page (#31) and its Provider page draw for the AI parts that stay samples until
  their rows exist: a provider's, a model's and a job's numbers (#257), the notes under the jobs,
  the coding agents' machines. The providers, their models and the jobs are a site's rows
  (`MishkaAutomation.Settings.Providers`, #255). Chat platforms, plugins and the hooks around a step are
  never samples: they are what mishka_installer holds (`MishkaAutomation.Settings.Channels`,
  `MishkaAutomation.Settings.Installed`, `MishkaAutomation.Settings.Pipeline`).

  Each function is a stand-in with a `# TODO:` that says what it waits for; `TODO.md`'s
  "## Settings" lists them.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  ## Models and providers

  @doc """
  A provider's numbers the page shows until the usage rows exist (#257): `spend` and `cap` this
  month, `calls` today, `refused` this week and `cache` hits, by its kind.
  """
  # TODO: read them from the usage rows (#257, #268)
  @spec provider_stats(String.t()) :: map()
  def provider_stats("anthropic"),
    do: %{spend: "$271.65", cap: "$298.60", calls: 14_194, refused: 3, cache: "71%"}

  def provider_stats("openai"),
    do: %{spend: "$26.70", cap: "$50.00", calls: 212, refused: 0, cache: "38%"}

  def provider_stats(_kind),
    do: %{spend: "$0.00", cap: "$0.00", calls: 0, refused: 0, cache: "n/a"}

  @model_calls %{
    "claude-fable-5-2" => 96,
    "claude-opus-5-5" => 1844,
    "claude-sonnet-5-5" => 2311,
    "claude-haiku-5-5" => 9880
  }

  @doc "A model's calls today, by its id, until the usage rows exist (#257)."
  # TODO: count them from the usage rows (#257, #268)
  @spec model_calls(String.t()) :: non_neg_integer()
  def model_calls(id), do: Map.get(@model_calls, id, 0)

  @job_calls %{
    "default" => 1204,
    "fast_cheap" => 9880,
    "writing" => 2311,
    "hardest" => 96,
    "judge" => 640
  }

  @doc "A job's calls today, by its key, until the usage rows exist (#257)."
  # TODO: count them from the usage rows (#257, #268)
  @spec job_calls(String.t()) :: non_neg_integer()
  def job_calls(key), do: Map.get(@job_calls, key, 0)

  @doc """
  The notes under the jobs: `title`, `ok?` (green), what it means and its rows, opened in a
  drawer. A note whose numbers are samples has `sample`, what the "Sample" chip says on hover.
  """
  # TODO: read the conformance test, the cache hits and the refusals from the AI plugin's usage rows
  @spec model_facts() :: [map()]
  def model_facts do
    [
      %{
        title: gettext("Conformance test passed 11 Nov"),
        sample: gettext("A sample until the conformance test runs on the models of this site."),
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
        sample: gettext("A sample until the AI steps record their calls."),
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
        sample: gettext("A sample until the AI steps record their calls."),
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
