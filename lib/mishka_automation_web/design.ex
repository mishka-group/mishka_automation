# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Design do
  @moduledoc """
  The Automation design's fixed vocabulary, in one place: the five tones, the six workflow states,
  the seven run states, the seven step kinds, the four levels, the four kinds of decision card and
  the six trigger kinds. Every page and every component reads its label, colour and icon from here,
  so "one colour for one state" (the design's Patterns board) holds by construction.

  The values are copied from the design (`kit2/data.js`, `data/workflow.js`, `data/cards.js`,
  `data/quality.js`, `runtime.js`). Colours are whole Tailwind classes, never built from parts,
  because the admin stylesheet is compiled from the classes it finds spelled out in the source.

  Each entry is a map:

    * `:label`: the words, translated through `MishkaCmsCore.Gettext`.
    * `:bg`, `:fg`, `:border`: the tinted pill (background, text, border).
    * `:dot`: the dot beside the label.
    * `:pulse`: the moving ring for a state that is happening now (`nil` for a past fact).
    * `:icon`: the design icon, for kinds and triggers (`MishkaAutomationWeb.Design.Icons`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc "A tone of the design: a tinted background, its text, a dot and a border."
  @type tone :: :ok | :warn | :bad | :info | :mute | :blue

  @typedoc "One entry of a vocabulary."
  @type entry :: %{
          required(:label) => String.t(),
          required(:bg) => String.t(),
          required(:fg) => String.t(),
          required(:dot) => String.t(),
          required(:border) => String.t(),
          optional(:pulse) => String.t() | nil,
          optional(:icon) => String.t(),
          optional(:rule) => String.t(),
          optional(:text) => String.t(),
          optional(:example) => String.t()
        }

  @tones %{
    ok: %{
      bg: "bg-[#edf7f1]",
      fg: "text-[#177a53]",
      dot: "bg-[#1f9d6b]",
      border: "border-[#cfe9dc]"
    },
    warn: %{
      bg: "bg-[#fdf3dc]",
      fg: "text-[#8a5a00]",
      dot: "bg-[#e0a23a]",
      border: "border-[#f0e1b8]"
    },
    bad: %{
      bg: "bg-[#fbeef1]",
      fg: "text-[#a23a52]",
      dot: "bg-[#c8546d]",
      border: "border-[#f0d5dc]"
    },
    info: %{
      bg: "bg-[#f2f1fc]",
      fg: "text-[#4f4bcc]",
      dot: "bg-[#6d69e6]",
      border: "border-[#dcdaf7]"
    },
    mute: %{
      bg: "bg-[#f2f1ec]",
      fg: "text-[#5c5a54]",
      dot: "bg-[#a8a5a0]",
      border: "border-[#e4e2dc]"
    },
    blue: %{
      bg: "bg-[#eef1fb]",
      fg: "text-[#3d55b8]",
      dot: "bg-[#3d55b8]",
      border: "border-[#d9dff5]"
    }
  }

  @pulse %{
    ok: "mk-pulse-g",
    warn: "mk-pulse-a",
    info: "mk-pulse-i"
  }

  @doc "The classes of one tone."
  @spec tone(tone()) :: %{bg: String.t(), fg: String.t(), dot: String.t(), border: String.t()}
  def tone(name), do: Map.fetch!(@tones, name)

  @doc "Every tone name."
  @spec tones() :: [tone()]
  def tones, do: [:ok, :warn, :bad, :info, :mute, :blue]

  @doc """
  The six states of a workflow, the same on every page and in every address (#75). `:pulse` is set for the two that are
  happening now: a run is going, or a run stopped for a person. An archived workflow's own page
  shows `:archived`, which no list filters by.
  """
  @spec workflow_states() :: [atom()]
  def workflow_states, do: [:failing, :waiting, :running, :healthy, :paused, :draft]

  @spec workflow_state(atom()) :: entry()
  def workflow_state(:failing), do: entry(:bad, gettext("Failing"))
  def workflow_state(:waiting), do: entry(:warn, gettext("Waiting for you"), pulse: :warn)
  def workflow_state(:running), do: entry(:info, gettext("Running"), pulse: :info)
  def workflow_state(:healthy), do: entry(:ok, gettext("Healthy"))
  def workflow_state(:never_ran), do: entry(:mute, gettext("Not run yet"))
  def workflow_state(:paused), do: entry(:mute, gettext("Paused"))
  def workflow_state(:draft), do: entry(:mute, gettext("Draft"), dot: "bg-[#d6d3cb]")
  def workflow_state(:archived), do: entry(:mute, gettext("Archived"), dot: "bg-[#d6d3cb]")
  def workflow_state(:needs), do: entry(:warn, gettext("Waits for a tool"))
  def workflow_state(:unreadable), do: entry(:bad, gettext("Starts nothing"))

  @doc "What each workflow state means, as the Patterns board says it."
  @spec workflow_state_meaning(atom()) :: String.t()
  def workflow_state_meaning(:healthy), do: gettext("Ran to the end, and its checks passed.")
  def workflow_state_meaning(:running), do: gettext("A run is going now.")
  def workflow_state_meaning(:waiting), do: gettext("A run stopped for a person.")
  def workflow_state_meaning(:failing), do: gettext("The latest run failed.")
  def workflow_state_meaning(:paused), do: gettext("Starts nothing until it is turned on.")
  def workflow_state_meaning(:draft), do: gettext("Never published.")

  def workflow_state_meaning(:archived),
    do: gettext("Starts nothing and is hidden from the list.")

  @doc "The thirteen states of one run; `:warned` is one that ended well with a warning."
  @spec run_states() :: [atom()]
  def run_states,
    do: [
      :held,
      :needs,
      :run,
      :wait,
      :budget,
      :timer,
      :fail,
      :ok,
      :asked,
      :warned,
      :stopped,
      :skipped,
      :sandbox
    ]

  @spec run_state(atom()) :: entry()
  def run_state(:held), do: entry(:mute, gettext("Waits its turn"))
  def run_state(:needs), do: entry(:warn, gettext("Waits: something is off"))
  def run_state(:run), do: entry(:info, gettext("Running"), pulse: :info)
  def run_state(:wait), do: entry(:warn, gettext("Waits for a person"), pulse: :warn)
  def run_state(:budget), do: entry(:warn, gettext("Held by a budget"))
  def run_state(:timer), do: entry(:info, gettext("Running"), pulse: :info)
  def run_state(:fail), do: entry(:bad, gettext("Failed"))
  def run_state(:ok), do: entry(:ok, gettext("Finished well"))
  def run_state(:asked), do: entry(:ok, gettext("Finished, asked a person"), dot: "bg-[#e0a23a]")
  def run_state(:warned), do: entry(:warn, gettext("Finished with a warning"))
  def run_state(:stopped), do: entry(:mute, gettext("Stopped"))
  def run_state(:skipped), do: entry(:mute, gettext("Skipped"))
  def run_state(:sandbox), do: entry(:blue, gettext("Sandbox"))

  @doc "The seven kinds of step, each with its tile colour and icon."
  @spec step_kinds() :: [atom()]
  def step_kinds, do: [:auto, :ai, :tool, :check, :human, :agent, :branch]

  @spec step_kind(atom()) :: entry()
  def step_kind(:auto), do: entry(:mute, gettext("Automation"), icon: "bolt")

  def step_kind(:ai),
    do: entry(:info, gettext("AI step"), icon: "spark")

  def step_kind(:tool), do: entry(:blue, gettext("Tool call"), icon: "plug")

  def step_kind(:check),
    do: entry(:ok, gettext("Check"), icon: "shield", bg: "bg-[#e9f6ef]")

  def step_kind(:human), do: entry(:warn, gettext("A person decides"), icon: "user")

  def step_kind(:agent),
    do: entry(:info, gettext("Coding agent"), icon: "code", bg: "bg-[#eeedfb]")

  def step_kind(:branch), do: entry(:mute, gettext("Condition"), icon: "branch")

  @doc """
  The four levels of autonomy, each with its own colour, the same on every Automation page: sand,
  green, lilac and near-black. `:bg` and `:fg` draw a level's pill, `:dot` is its strong colour (a
  bar, a dot), `:border` the edge of a tinted card. `:rule` is the short rule the pages print beside
  the level, `:text` the sentence that explains it as the engine's gate does it
  (`MishkaAutomation.Trust.Gate`), `:example` the level at work on an email about a sale.
  """
  @spec levels() :: [1..4]
  def levels, do: [1, 2, 3, 4]

  @spec level(1..4) :: entry()
  def level(1) do
    %{
      label: gettext("Level {$n}", n: 1),
      rule: gettext("Asks before every step"),
      text: gettext("Every step that reads or changes something waits for a person."),
      example:
        gettext(
          "An email about a sale: it waits for your yes before it reads the list, before it writes the draft and before it sends."
        ),
      bg: "bg-[#f6efe1]",
      fg: "text-[#7a5a1e]",
      dot: "bg-[#d9b878]",
      border: "border-[#e8dbc0]"
    }
  end

  def level(2) do
    %{
      label: gettext("Level {$n}", n: 2),
      rule: gettext("Asks before outside or permanent steps"),
      text:
        gettext(
          "Reads and changes it can undo run alone. A step that reaches another system or cannot be undone waits for a person."
        ),
      example:
        gettext(
          "An email about a sale: it reads the list and writes the draft alone, then asks before it sends."
        ),
      bg: "bg-[#e8f5ee]",
      fg: "text-[#177a53]",
      dot: "bg-[#4fb486]",
      border: "border-[#c6e6d3]"
    }
  end

  def level(3) do
    %{
      label: gettext("Level {$n}", n: 3),
      rule: gettext("Today the same as level 2"),
      text:
        gettext(
          "It asks before outside or permanent steps, as level 2 does. Such a step runs alone only when a confidence plugin says it is sure, and none is installed by default."
        ),
      example: gettext("An email about a sale: today it asks before it sends, as level 2 does."),
      bg: "bg-[#eeedfb]",
      fg: "text-[#4f4bcc]",
      dot: "bg-[#8b87ea]",
      border: "border-[#d3d1f3]"
    }
  end

  def level(4) do
    %{
      label: gettext("Level {$n}", n: 4),
      rule: gettext("Runs alone, reports after"),
      text:
        gettext(
          "Every step runs on its own and is reported after. Risk classes and Never allowed still hold."
        ),
      example: gettext("An email about a sale: it sends, and tells you after."),
      bg: "bg-[#17161a]",
      fg: "text-white",
      dot: "bg-[#17161a]",
      border: "border-[#17161a]"
    }
  end

  @doc "The four kinds of decision card on the Decisions deck."
  @spec card_kinds() :: [atom()]
  def card_kinds, do: [:pub, :out, :risk, :ask]

  @spec card_kind(atom()) :: entry()
  def card_kind(:pub), do: entry(:warn, gettext("Public change"))
  def card_kind(:out), do: entry(:info, gettext("Outside action"))
  def card_kind(:risk), do: entry(:bad, gettext("Risky action"))
  def card_kind(:ask), do: entry(:mute, gettext("Question"))

  @doc "The six ways a workflow starts."
  @spec trigger_kinds() :: [atom()]
  def trigger_kinds, do: [:manual, :schedule, :webhook, :event, :chat, :signal]

  @spec trigger_kind(atom()) :: entry()
  def trigger_kind(:manual), do: entry(:mute, gettext("By hand"), icon: "play")
  def trigger_kind(:schedule), do: entry(:mute, gettext("On a schedule"), icon: "clock")
  def trigger_kind(:webhook), do: entry(:mute, gettext("A webhook"), icon: "link")
  def trigger_kind(:event), do: entry(:mute, gettext("A CMS event"), icon: "bolt")
  def trigger_kind(:chat), do: entry(:mute, gettext("A chat message"), icon: "chat")
  def trigger_kind(:signal), do: entry(:mute, gettext("A signal"), icon: "pulse")

  @doc """
  The trigger kinds whose words hold `word`, as the search box finds "schedule" or "hand" in them:
  the label of each way a workflow starts and the word of its filter option.
  """
  @spec trigger_kinds_named(String.t()) :: [String.t()]
  def trigger_kinds_named(word) do
    word = String.downcase(word)

    for kind <- trigger_kinds(),
        String.contains?(
          String.downcase(trigger_kind(kind).label <> " " <> trigger_option(kind)),
          word
        ),
        do: to_string(kind)
  end

  @doc "The words of a trigger kind in the \"Starts from\" filter (#28)."
  @spec trigger_option(atom()) :: String.t()
  def trigger_option(:manual), do: gettext("By hand")
  def trigger_option(:schedule), do: gettext("A schedule")
  def trigger_option(:event), do: gettext("A CMS event")
  def trigger_option(:webhook), do: gettext("A webhook")
  def trigger_option(:chat), do: gettext("A chat message")
  def trigger_option(:signal), do: gettext("A signal")

  @doc "The words of an autonomy level (1 to 4) in the \"Level\" filter (#28)."
  @spec level_option(1..4) :: String.t()
  def level_option(1), do: gettext("Level 1 · asks before every step")
  def level_option(2), do: gettext("Level 2 · asks before outside or permanent steps")
  def level_option(3), do: gettext("Level 3 · today the same as level 2")
  def level_option(4), do: gettext("Level 4 · runs alone")

  @doc """
  How a workflow starts, in a few words, from its trigger as stored (`%{"type" => …, "settings" =>
  …}`, or that map as JSON text, as a read of part of a JSON column gives it): "By hand",
  "Every night at 02:00", "Blog: a post is published"…, in its trigger type's own words
  (`title/1` of `MishkaAutomation.TriggerType`).
  """
  @spec trigger_text(map() | nil) :: String.t()
  def trigger_text(%{"type" => type} = trigger) when is_binary(type) do
    case MishkaAutomation.Plugins.fetch(:trigger_types, type) do
      {:ok, module} -> module.title(trigger["settings"] || %{})
      :error -> gettext("By hand")
    end
  end

  def trigger_text(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{} = trigger} -> trigger_text(trigger)
      _not_a_trigger -> gettext("By hand")
    end
  end

  def trigger_text(_trigger), do: gettext("By hand")

  defp entry(tone, label, opts \\ []) do
    base = tone(tone)
    pulse = opts |> Keyword.get(:pulse) |> then(&(&1 && Map.fetch!(@pulse, &1)))

    base
    |> Map.merge(%{label: label, pulse: pulse})
    |> Map.merge(Map.new(Keyword.take(opts, [:icon, :dot, :bg])))
  end
end
