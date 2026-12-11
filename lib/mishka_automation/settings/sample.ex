# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Sample do
  @moduledoc """
  What the Settings page (#31) and its Connection, Provider and Plugin pages draw where Automation
  keeps no data yet: model providers, their models and the jobs that pick a model, the coding
  agents' machines, chat platforms, the plugins Automation will be built from, the plugins' hooks
  around a step, a connection's calls and who uses it, a provider's numbers.

  Each function is a stand-in with a `# TODO:` that says what it waits for; `TODO.md`'s
  "## Settings" lists them. What a person sets on top of them (a job's model, a plugin switched
  off, the order of the hooks, what a role may do) is kept per site in the core's settings
  (`MishkaAutomation.Settings.StandIns`), so the pages work as they will once the plugins read it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Events
  alias MishkaAutomation.Workflow.Trust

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
    count = ngettext("1 model", "%{count} models", length(models))
    if default?, do: gettext("%{models} · the default", models: count), else: count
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

  ## Chat channels

  @doc """
  The chat platforms of a site: `letter`, `name`, `sub`, what it `hears`, `tone`, `plugin` (its
  Plugin page), `connection` (its account), `service` (what that account is: `:chat` for a chat
  bot, `:oauth_app` for an app a person signed in to) and `installed?`.
  """
  # TODO: read the platforms from the channels plugin's `automation:channels` event once it exists
  @spec channels() :: [map()]
  def channels do
    [
      %{
        letter: "T",
        name: "Telegram",
        sub: gettext("2 teams · 1 channel, 4 direct chats"),
        hears: gettext("hears only what is meant for it"),
        tone: :b,
        plugin: "mishka_automation_telegram",
        connection: "Telegram bot",
        service: :chat,
        installed?: true
      },
      %{
        letter: "D",
        name: "Discord",
        sub: gettext("1 team · Mishka Community, 3 rooms"),
        hears: gettext("commands and buttons"),
        tone: :l,
        plugin: "mishka_automation_discord",
        connection: "Discord application",
        service: :chat,
        installed?: true
      },
      %{
        letter: "S",
        name: "Slack",
        sub: gettext("3 teams · #support, #releases, #general"),
        hears: gettext("mentions and direct messages"),
        tone: :g,
        plugin: "mishka_automation_slack",
        connection: "Slack workspace",
        service: :chat,
        installed?: true
      },
      %{
        letter: "G",
        name: gettext("GitHub issues"),
        sub: gettext("1 team · mishka-group, 6 repositories · comes in as signals"),
        hears: gettext("labels and comments"),
        tone: :n,
        plugin: nil,
        connection: "GitHub · mishka-group",
        service: :oauth_app,
        installed?: true
      },
      %{
        letter: "X",
        name: gettext("X direct messages"),
        sub: gettext("Comes with a later plugin"),
        hears: nil,
        tone: :n,
        plugin: nil,
        connection: nil,
        service: nil,
        installed?: false
      }
    ]
  end

  ## Plugins

  @doc """
  The plugins Automation is built from: `id` (its package), `title`, `adds`, the `events` it
  uses, `icon`, `tone`, `used` (workflows that use what it adds: `:all`, a number, or
  `{number, unit}` when it counts something else, such as `{12, :bots}`), `core?` (always on),
  `off?` (off unless a site turns it on), its `version` (`"0.0.1"` for one still to come), what
  it `gives` (`{kind, what}`), its `settings` (the keys of
  a gervaz `:key_map`, kept in `MishkaAutomation.Settings.StandIns`), the `hooks` it adds and the
  `page` where it shows. The engine is Automation itself; the rest are the plugins still to come.
  """
  # TODO: drop each plugin here once its package registers on an automation event;
  # MishkaAutomation.Settings.Installed lists it from mishka_installer then
  @spec plugins() :: [map()]
  def plugins do
    [
      plugin("mishka_automation", gettext("The engine"),
        adds: gettext("Workflows, runs, decisions, 4 core steps and 4 triggers"),
        events: [],
        icon: "flow",
        tone: :l,
        used: :all,
        core?: true,
        page: :workflows,
        gives: [
          {gettext("Step types"), gettext("Map data, Condition, Wait, A person decides")},
          {gettext("Triggers"), gettext("By hand, a schedule, a webhook, a CMS event")},
          {gettext("Events it offers"),
           Enum.join(
             [
               Events.step_types(),
               Events.trigger_types(),
               Events.step_before_run(),
               Events.step_after_run(),
               Events.step_on_error()
             ],
             ", "
           )},
          {gettext("Admin pages"),
           gettext("Overview, Workflows, Runs, Decisions, Templates, Settings")}
        ],
        settings: []
      ),
      plugin("mishka_automation_ai", gettext("AI steps and budgets"),
        adds: gettext("5 step types, model providers, usage rows and budgets"),
        events: [Events.step_types(), "automation:models"],
        icon: "spark",
        tone: :l,
        used: 412,
        page: :models,
        gives: [
          {gettext("Step types"),
           gettext("Ask a model, Extract, Classify, Agent with tools, Judge")},
          {gettext("Hooks"),
           gettext(
             "Budget gate (before), Build the prompt (before), Post the cost (after), Use the fallback model (on error)"
           )},
          {gettext("Events it offers"), "automation:models"},
          {gettext("Admin pages"), gettext("Settings: Models and providers")}
        ],
        settings: [
          [
            name: "cache",
            type: :toggle,
            label: gettext("Use the prompt cache"),
            note:
              gettext(
                "A repeated start of a prompt is read from the cache of the provider. It lowers the cost."
              ),
            default: true
          ],
          [
            name: "think",
            type: :select,
            label: gettext("Thinking"),
            options: [
              {gettext("Adaptive, set by the effort of the job"), "effort"},
              {gettext("Off"), "off"}
            ],
            default: "effort"
          ],
          [
            name: "out",
            type: :number,
            label: gettext("Longest answer"),
            unit: gettext("tokens"),
            default: 8000,
            min: 256,
            max: 64_000
          ],
          [
            name: "keep",
            type: :number,
            label: gettext("Keep usage rows for"),
            unit: gettext("days"),
            default: 400,
            min: 30,
            max: 3650,
            note: gettext("Budgets and the ledger are counted from these rows.")
          ]
        ]
      ),
      plugin("mishka_automation_mcp", gettext("MCP hub and CMS tools"),
        adds: gettext("The hub address, 24 CMS tools and the assistant in the builder"),
        events: ["routes(:api)"],
        icon: "plug",
        tone: :b,
        used: 61,
        page: :workflows,
        gives: [
          {gettext("Tools"), gettext("24 CMS tools: pages, posts, media, users, settings")},
          {gettext("Routes"), gettext("The hub address /mcp, through routes(:api)")},
          {gettext("Other"), gettext("The assistant in the builder")}
        ],
        settings: [
          [
            name: "rate",
            type: :number,
            label: gettext("Calls each minute, per caller"),
            unit: gettext("calls"),
            default: 120,
            min: 10,
            max: 6000
          ],
          [
            name: "search",
            type: :number,
            label: gettext("Use tool search above"),
            unit: gettext("tools"),
            default: 20,
            min: 5,
            max: 200,
            note:
              gettext(
                "With more tools than this, an agent searches for a tool and does not get the whole list."
              )
          ],
          [
            name: "breaker",
            type: :number,
            label: gettext("Turn a server off after"),
            unit: gettext("failed calls in a row"),
            default: 5,
            min: 2,
            max: 50,
            span: 2
          ]
        ]
      ),
      plugin("mishka_automation_knowledge", gettext("Second brain"),
        adds: gettext("Notes, search by meaning, 2 step types and a tool for agents"),
        events: ["automation:memory", Events.step_types()],
        icon: "book",
        tone: :g,
        used: 138,
        page: :workflows,
        gives: [
          {gettext("Step types"), gettext("Read from memory, Write to memory")},
          {gettext("Tools"), gettext("knowledge.search for agents")},
          {gettext("Hooks"), gettext("Add notes and lessons (before), Write memory (after)")}
        ],
        settings: [
          [
            name: "scope",
            type: :select,
            label: gettext("A new note starts as"),
            options: [
              {gettext("Yours alone"), "user"},
              {gettext("Its project"), "project"},
              {gettext("The whole site"), "site"}
            ],
            default: "project"
          ],
          [
            name: "piece",
            type: :number,
            label: gettext("Size of one piece"),
            unit: gettext("tokens"),
            default: 400,
            min: 100,
            max: 2000
          ],
          [
            name: "old",
            type: :number,
            label: gettext("Mark a note old after"),
            unit: gettext("days"),
            default: 180,
            min: 7,
            max: 3650
          ]
        ]
      ),
      plugin("mishka_automation_channels", gettext("Chat channels"),
        adds: gettext("The shared base for chat platforms: accounts, rooms, linking and rules"),
        events: ["automation:channels", Events.trigger_types()],
        icon: "chat",
        tone: :g,
        used: 27,
        page: :channels,
        gives: [
          {gettext("Triggers"), gettext("A chat message")},
          {gettext("Hooks"), gettext("Tell the channel (after)")},
          {gettext("Events it offers"), "automation:channels"}
        ],
        settings: [
          [
            name: "code",
            type: :number,
            label: gettext("A link code works for"),
            unit: gettext("minutes"),
            default: 10,
            min: 1,
            max: 1440
          ],
          [
            name: "guest",
            type: :select,
            label: gettext("A person who is not linked"),
            options: [
              {gettext("Is answered, cannot give work"), "answer"},
              {gettext("Is not answered"), "ignore"}
            ],
            default: "answer"
          ]
        ]
      ),
      plugin("mishka_automation_telegram", "Telegram",
        adds: gettext("A channel plugin: the Telegram bot account of a site"),
        events: ["automation:channels"],
        icon: "send",
        tone: :b,
        used: 9,
        page: :channels,
        gives: [
          {gettext("Channel"), gettext("Telegram: private chats, groups and channels")},
          {gettext("Arrives by"), gettext("A webhook with a secret header")}
        ],
        settings: [
          [
            name: "listen",
            type: :select,
            label: gettext("A new bot hears"),
            options: [
              {gettext("Only what is meant for it"), "narrow"},
              {gettext("Every message of its groups"), "wide"}
            ],
            default: "narrow",
            span: 2
          ]
        ]
      ),
      plugin("mishka_automation_slack", "Slack",
        adds: gettext("A channel plugin: your own Slack app"),
        events: ["automation:channels"],
        icon: "chat",
        tone: :l,
        used: 6,
        page: :channels,
        gives: [
          {gettext("Channel"), gettext("Slack: mentions and direct messages")},
          {gettext("Arrives by"), gettext("The Events API with a signature")}
        ],
        settings: [
          [
            name: "thread",
            type: :toggle,
            label: gettext("Answer in the thread that asked"),
            note: gettext("An answer never lands in the channel itself."),
            default: true
          ]
        ]
      ),
      plugin("mishka_automation_discord", "Discord",
        adds: gettext("A channel plugin: commands and buttons, mentions as a setting"),
        events: ["automation:channels"],
        icon: "chat",
        tone: :l,
        used: 2,
        page: :channels,
        gives: [
          {gettext("Channel"), gettext("Discord: /ask, /link, a command on a message, buttons")},
          {gettext("Arrives by"), gettext("Interactions over HTTPS with a signature")}
        ],
        settings: [
          [
            name: "listen",
            type: :select,
            label: gettext("A new bot hears"),
            options: [
              {gettext("Commands and buttons"), "narrow"},
              {gettext("Also mentions and direct messages"), "wide"}
            ],
            default: "narrow",
            span: 2
          ]
        ]
      ),
      plugin("mishka_automation_bots", gettext("Role bots"),
        adds: gettext("Bots in teams, wake reasons, handoffs and their budgets"),
        events: ["automation:run:before_start"],
        icon: "bot",
        tone: :a,
        used: {12, :bots},
        page: :people,
        gives: [
          {gettext("Hooks"), gettext("Wake limits and holds (before a run starts)")},
          {gettext("Other"), gettext("The mailbox of a team, service accounts for bots")}
        ],
        settings: [
          [
            name: "wakes",
            type: :number,
            label: gettext("Wakes a day, for one bot"),
            unit: gettext("wakes"),
            default: 60,
            min: 1,
            max: 1000
          ],
          [
            name: "depth",
            type: :number,
            label: gettext("A handoff goes at most"),
            unit: gettext("bots deep"),
            default: 2,
            min: 1,
            max: 5
          ],
          [
            name: "stuck",
            type: :number,
            label: gettext("Stop a bot after"),
            unit: gettext("wakes on one item with no progress"),
            default: 3,
            min: 2,
            max: 10,
            span: 2
          ]
        ]
      ),
      plugin("mishka_automation_coding", gettext("Coding agents"),
        adds: gettext("The agent.session step, the runner and the task tools"),
        events: [Events.step_types()],
        icon: "git",
        tone: :b,
        used: 19,
        page: :workflows,
        gives: [
          {gettext("Step types"), gettext("A coding agent session")},
          {gettext("Tools"),
           "tasks.list, tasks.claim, tasks.context, tasks.progress, tasks.ask, tasks.submit"}
        ],
        settings: [
          [
            name: "box",
            type: :select,
            label: gettext("Sandbox by default"),
            options: [
              {gettext("Container"), "container"},
              {gettext("gVisor"), "gvisor"},
              {gettext("microVM"), "microvm"}
            ],
            default: "container",
            note:
              gettext(
                "Untrusted work, such as a pull request from outside, always runs in gVisor or a microVM."
              ),
            span: 2
          ],
          [
            name: "rounds",
            type: :number,
            label: gettext("Fix rounds after a failed check"),
            unit: gettext("rounds"),
            default: 2,
            min: 0,
            max: 5
          ],
          [
            name: "wait",
            type: :number,
            label: gettext("A step waits for a machine"),
            unit: gettext("hours"),
            default: 2,
            min: 0,
            max: 72
          ]
        ]
      ),
      plugin("mishka_automation_checks", gettext("Checks and learning"),
        adds: gettext("3 check packs, the eval set and lessons"),
        events: ["automation:checks"],
        icon: "beaker",
        tone: :a,
        used: 203,
        page: :workflows,
        gives: [
          {gettext("Check packs it runs"), gettext("Elixir, JS and TypeScript, Content")},
          {gettext("Hooks"), gettext("Run the checks (after)")},
          {gettext("Events it offers"), "automation:checks"}
        ],
        settings: [
          [
            name: "differ",
            type: :toggle,
            label: gettext("A judge must use another model than the writer"),
            note: gettext("A model that grades its own work passes too much."),
            default: true
          ],
          [
            name: "lesson",
            type: :select,
            label: gettext("A lesson goes live"),
            options: [
              {gettext("After a person approves it"), "person"},
              {gettext("By itself, when the evals pass"), "evals"}
            ],
            default: "person"
          ]
        ]
      ),
      plugin("mishka_automation_trust", gettext("Autonomy levels"),
        adds: gettext("Gates, the ledger and the blocklist"),
        events: ["automation:step:before_run"],
        icon: "shield",
        tone: :r,
        used: :all,
        page: :workflows,
        settings_live?: true,
        gives: [
          {gettext("Hooks"), gettext("Level gate: may it run alone? (before)")},
          {gettext("Other"),
           gettext(
             "The ledger of every outside action, the list of actions that are never allowed"
           )}
        ],
        settings: [
          [
            name: "runs",
            type: :number,
            label: gettext("Runs at its level before it may ask to go up"),
            unit: gettext("runs"),
            default: Trust.defaults().runs,
            min: 5,
            max: 500,
            span: 2
          ],
          [
            name: "clean",
            type: :number,
            label: gettext("Of them, the last ones that must finish well in a row"),
            note: gettext("Never more than the runs above."),
            unit: gettext("runs in a row"),
            default: Trust.defaults().in_a_row,
            min: 1,
            max: 500,
            span: 2
          ],
          [
            name: "drop",
            type: :number,
            label: gettext("Drop a level after"),
            note: gettext("A cancelled run counts for neither side."),
            unit: gettext("failed runs in a row"),
            default: Trust.defaults().drop_after,
            min: 1,
            max: 20,
            span: 2
          ]
        ]
      ),
      plugin("mishka_automation_jizoku", gettext("Jizoku engine"),
        adds: gettext("Optional. Another engine, for graphs without loops"),
        events: ["optional"],
        icon: "cog",
        tone: :n,
        used: 0,
        off?: true,
        page: :workflows,
        gives: [
          {gettext("Engine"), gettext("Runs a workflow that has no loop on jizoku")},
          {gettext("Other"), gettext("Nothing else changes: the same steps, checks and pages")}
        ],
        settings: [
          [
            name: "use",
            type: :select,
            label: gettext("Use it for"),
            options: [
              {gettext("Workflows that choose it in their settings"), "ask"},
              {gettext("Every workflow without a loop"), "all"}
            ],
            default: "ask",
            span: 2
          ]
        ]
      )
    ]
  end

  defp plugin(id, title, opts) do
    %{
      id: id,
      title: title,
      adds: Keyword.fetch!(opts, :adds),
      events: Keyword.fetch!(opts, :events),
      icon: Keyword.fetch!(opts, :icon),
      tone: Keyword.fetch!(opts, :tone),
      used: Keyword.fetch!(opts, :used),
      core?: Keyword.get(opts, :core?, false),
      off?: Keyword.get(opts, :off?, false),
      version: Keyword.get(opts, :version, "0.0.1"),
      page: Keyword.fetch!(opts, :page),
      gives: Keyword.fetch!(opts, :gives),
      settings: Keyword.fetch!(opts, :settings),
      settings_live?: Keyword.get(opts, :settings_live?, false)
    }
  end

  @doc "The plugin `id`, or nil."
  @spec plugin(String.t()) :: map() | nil
  def plugin(id), do: Enum.find(plugins(), &(&1.id == id))

  ## The step pipeline

  @doc """
  The hooks plugins add around a step, by place (`:before`, `:after`, `:error`): `key`, `name`,
  `by` (the plugin), `on?` as it ships, `lock?` (false: a plugin's hook can be switched off) and
  the `priority` it ships at, the design's, among the engine's own acts
  (`MishkaAutomation.Engine.Hooks`). These are the plugins' still to come. The level gate is the
  engine's own act now (`automation.level_gate`), not a sample. The AI plugin's (budget gate,
  prompt, cost, fallback model) and the knowledge plugin's (notes, memory) come with the AI steps.
  Running the checks, telling a channel, undoing the finished steps and asking a person when a step
  fails are not AI, but each needs a plugin of its own that the design does not yet spell out (a
  check's verdicts, a channel's sending, a way back for every step, the card a failure opens; a
  group's "ask" fallback is a choice of the workflow, `MishkaAutomation.Fallback.Ask`), so they
  stay samples.
  """
  # TODO: drop each hook here once its plugin registers on the step events;
  # MishkaAutomation.Settings.Pipeline lists it from mishka_installer then
  @spec hooks() :: %{atom() => [map()]}
  def hooks do
    %{
      before: [
        hook("ai.budget_gate", gettext("Budget gate"), gettext("ai plugin"), 20),
        hook(
          "knowledge.notes",
          gettext("Add notes and lessons"),
          gettext("knowledge plugin"),
          30
        ),
        hook("ai.prompt", gettext("Build the prompt"), gettext("ai plugin"), 40)
      ],
      after: [
        hook("checks.run", gettext("Run the checks"), gettext("checks plugin"), 10),
        hook("ai.cost", gettext("Post the cost"), gettext("ai plugin"), 30),
        hook("knowledge.memory", gettext("Write memory"), gettext("knowledge plugin"), 40),
        hook("channels.tell", gettext("Tell the channel"), gettext("channels plugin"), 50, false)
      ],
      error: [
        hook("ai.fallback", gettext("Use the fallback model"), gettext("ai plugin"), 20),
        hook(
          "recovery.undo",
          gettext("Undo the finished steps"),
          gettext("a plugin still to come"),
          30
        ),
        hook("recovery.ask", gettext("Ask a person"), gettext("a plugin still to come"), 40)
      ]
    }
  end

  defp hook(key, name, by, priority, on? \\ true),
    do: %{key: key, name: name, by: by, priority: priority, on?: on?, lock?: false}

  ## A connection

  @doc """
  What a connection's page draws beside the connection itself: `used` (workflows that use it),
  `calls` today, `refused` today, the `bars` of its calls in the last 24 hours (`{ok, refused}`
  each hour), its latest `log` lines and the `users` that use it.
  """
  # TODO: count a connection's calls and its users from the engine's journal
  # (MishkaAutomation.RunEvent) once a step records the connection it used
  @spec connection_use(String.t()) :: map()
  def connection_use(name) do
    seed = :erlang.phash2(name, 97)

    %{
      used: rem(seed, 40) + 2,
      calls: 60 + rem(seed * 7, 120),
      refused: 0,
      bars: for(hour <- 0..23, do: {12 + rem(seed + hour * 13, 70), 0}),
      log: [
        {"14:21", gettext("Release watcher · GET /repos/…/releases"), gettext("200, 140 ms"),
         :ok},
        {"14:05", gettext("Fix an issue · POST /repos/…/issues/412/comments"),
         gettext("201, 220 ms"), :ok},
        {"13:52", gettext("Nightly CVE check · GET /advisories"), gettext("200, 310 ms"), :ok},
        {"13:40", gettext("Triage new issues · GET /repos/…/issues"), gettext("200, 180 ms"), :ok}
      ],
      users: [
        {gettext("Release watcher"), gettext("Read the release"), "http", gettext("5 min ago")},
        {gettext("Fix an issue"), gettext("Open a pull request"), "agent.session",
         gettext("1 h ago")},
        {gettext("Nightly CVE check"), gettext("Read the advisories"), "http",
         gettext("3 h ago")},
        {gettext("Triage new issues"), gettext("Label the issue"), "http", gettext("yesterday")}
      ]
    }
  end
end
