# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.SkillParts do
  @moduledoc """
  The drawn parts of the page of one skill (#65, board `Skill`): its band, its four numbers and
  what each tab holds, from what `MishkaAutomation.Skills.Page` reads. The page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Library.Skill`) answers every press.

  The words say what holds today: a skill's `SKILL.md` goes with every call of a step that names it,
  after the step's own words, its other files only when the model asks for one `SKILL.md` names, and
  the examples of the workflows that use it try a new version before it goes live (#334).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.OnSkill
  alias MishkaAutomation.PlainWords
  alias MishkaAutomation.Skills
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.{AnsweredBy, Components, Routes}
  alias MishkaAutomationWeb.Evals.Words, as: Evals
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @lately_cols "grid-cols-[72px_minmax(0,1fr)_100px]"
  @file_cols "grid-cols-[minmax(0,1fr)_minmax(0,1.4fr)_100px_100px_170px]"
  @used_cols "grid-cols-[minmax(0,1.2fr)_minmax(0,1.2fr)_140px_130px]"

  @doc "The state of `skill` at its head: `{tone, words}`."
  @spec state(map()) :: {atom(), String.t()}
  def state(%{off: %{}}), do: {:mute, gettext("Turned off")}
  def state(%{live: nil}), do: {:info, gettext("A draft, not live yet")}
  def state(%{draft: draft}) when is_integer(draft), do: {:ok, gettext("In use · a draft waits")}
  def state(_skill), do: {:ok, gettext("In use")}

  @doc "The name of a skill's category."
  @spec category(String.t()) :: String.t()
  def category("writing"), do: gettext("Writing")
  def category("engineering"), do: gettext("Engineering")
  def category("support"), do: gettext("Support")
  def category(category), do: category

  @doc "The workflows of `count` as words."
  @spec workflows(non_neg_integer()) :: String.t()
  def workflows(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  @doc "How many workflows name it, as the start of a sentence."
  @spec named(non_neg_integer()) :: String.t()
  def named(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No workflow names it yet}}\none {{1 workflow names it}}\n* {{{$count} workflows name it}}",
        count: count
      )

  ## Over the tabs

  @doc "What to know before anything else: that it is off, who may change it, or that it is only a draft."
  attr(:skill, :map, required: true)
  attr(:writer?, :boolean, required: true)

  def band(%{skill: %{off: %{}}} = assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="stop" testid="skill-off">
      <span class="block font-bold">
        {if @skill.off.by,
          do:
            gettext("Turned off by {$name}, {$ago}",
              name: @skill.off.by,
              ago: WorkflowParts.ago(@skill.off.at)
            ),
          else: gettext("Turned off {$ago}", ago: WorkflowParts.ago(@skill.off.at))}
      </span>
      <span :if={@skill.off.why} class="block" data-testid="skill-off-why">{@skill.off.why}</span>
      {gettext("No step loads it. The steps that name it run without its rules.")}
      <:actions :if={@skill.editable?}>
        <Components.action_button phx-click="turn_on" data-testid="skill-band-on">
          {gettext("Turn it on")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def band(%{skill: %{source: :plugin}} = assigns) do
    ~H"""
    <Components.banner tone={:info} icon="plug" testid="skill-plugin">
      {if @skill.plugin,
        do:
          gettext("The plugin {$plugin} brings this skill. It is changed there, not here.",
            plugin: PlainWords.plugin(@skill.plugin)
          ),
        else: gettext("A plugin brings this skill. It is changed there, not here.")}
      <:actions :if={@skill.plugin}>
        <Components.action_button
          navigate={Routes.plugin_path(@skill.plugin)}
          data-testid="skill-plugin-open"
        >
          {gettext("Open the plugin")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def band(%{skill: %{source: :global, editable?: false}, writer?: true} = assigns) do
    ~H"""
    <Components.banner tone={:info} icon="info" testid="skill-global">
      {gettext("Every site shares this skill. Only a master changes it, on All sites.")}
    </Components.banner>
    """
  end

  def band(%{skill: %{live: nil}} = assigns) do
    ~H"""
    <Components.banner tone={:info} icon="info" testid="skill-draft-only">
      {gettext("No step can use it until its first version is live.")}
      <:actions :if={@skill.editable?}>
        <Components.action_button
          phx-click="go_live"
          phx-value-number={@skill.draft}
          data-testid="skill-band-live"
        >
          {gettext("Make it live")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  def band(assigns), do: ~H""

  @doc "The four numbers over the tabs."
  attr(:skill, :map, required: true)
  attr(:counts, :map, required: true)

  def stats(assigns) do
    assigns = assign(assigns, :loaded, loaded(assigns.skill, assigns.counts))

    ~H"""
    <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="skill-stats">
      <Frame.stat
        compact
        testid="skill-stat-files"
        label={gettext("Files")}
        value={@skill.files}
        note={files_note(@skill)}
      />
      <Frame.stat
        compact
        testid="skill-stat-size"
        label={gettext("It adds to a call")}
        value={Localized.number(@skill.call_tokens)}
        note={gettext("tokens, {$n} with all its files", n: Localized.number(@skill.tokens))}
      />
      <Frame.stat
        compact
        testid="skill-stat-used"
        label={gettext("Used by")}
        value={workflows(@counts.workflows)}
        note={gettext("name it in an AI step or a Coding agent")}
      />
      <Frame.stat
        compact
        testid="skill-stat-loaded"
        label={gettext("Loaded in")}
        value={elem(@loaded, 0)}
        note={elem(@loaded, 1)}
      />
    </div>
    """
  end

  defp files_note(%{live: nil}), do: gettext("live: none, it is only a draft")
  defp files_note(%{files: 1}), do: gettext("its rules, in one file")

  defp files_note(%{files: files}),
    do: gettext("its rules, and {$count :number} more beside them", count: files - 1)

  # What it loaded in before it was turned off says nothing of now.
  defp loaded(%{off: %{}}, _counts), do: {"0%", gettext("it is off, so no step loads it")}

  defp loaded(_skill, %{runs: runs, loaded: loaded}) do
    note =
      gettext(
        ".input {$count :number}\n.match $count\n0 {{no run reached it yet}}\none {{of the 1 run that reached it}}\n* {{of the {$count} runs that reached it}}",
        count: runs
      )

    {if(runs == 0, do: "—", else: "#{round(loaded * 100 / runs)}%"), note}
  end

  ## Overview

  @doc "The Overview: when it applies, where it loaded lately, what of it is sent and how it stands beside a step's own words."
  attr(:skill, :map, required: true)
  attr(:uses, :list, required: true)
  attr(:fresh, :list, required: true)

  attr(:standing, :map,
    default: nil,
    doc: "what the examples of the workflows that use it said last"
  )

  def overview(assigns) do
    assigns =
      assign(assigns, facts: about(assigns.skill, assigns.standing), sent: sent(assigns.skill))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4">
      <Components.block
        title={gettext("When it applies")}
        sub={
          gettext(
            "Its description is one sentence at the top of SKILL.md. The model reads it above the rules."
          )
        }
        span={7}
        testid="skill-about"
      >
        <Components.facts rows={@facts} mono={[gettext("Short name")]} />
      </Components.block>
      <.lately
        uses={if @skill.off, do: [], else: @uses}
        fresh={@fresh}
        off?={@skill.off != nil}
      />
      <Components.block
        title={gettext("What is sent of it")}
        sub={gettext("A skill is a folder with a SKILL.md, not a longer prompt.")}
        testid="skill-sent"
      >
        <Components.drawer_list items={@sent} roomy />
      </Components.block>
      <Components.block
        title={gettext("Beside the step's own words")}
        sub={gettext("How a skill stands in what the model gets.")}
        testid="skill-standing"
      >
        <Components.drawer_list items={standing()} roomy />
      </Components.block>
    </div>
    """
  end

  defp about(skill, standing) do
    [
      {gettext("Its description"), skill.summary, "skill-summary"},
      {gettext("Short name"), skill.slug},
      {gettext("Category"), category(skill.category)},
      {gettext("Came from"), came_from(skill), "skill-source"},
      {gettext("Who may use it"), kept_for(skill.kept), "skill-kept"},
      {gettext("Evals of the parts that use it"), standing(skill, standing), "skill-evals"}
    ]
  end

  defp standing(%{off: %{}}, _standing), do: gettext("not checked while it is off")

  defp standing(_skill, nil), do: "—"

  defp standing(_skill, %{parts: 0}),
    do: gettext("none: no workflow that uses it has an example")

  defp standing(_skill, %{cases: 0}), do: gettext("not run yet")

  defp standing(_skill, %{untried: 0} = standing),
    do: gettext("{$n} of {$of} pass with it", n: standing.passing, of: standing.cases)

  defp standing(_skill, standing),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$n} of {$of} pass with it, and 1 workflow did not run its examples yet}}\n* {{{$n} of {$of} pass with it, and {$count} workflows did not run their examples yet}}",
        count: standing.untried,
        n: standing.passing,
        of: standing.cases
      )

  defp came_from(%{source: :plugin, plugin: nil}), do: gettext("A plugin")

  defp came_from(%{source: :plugin, plugin: plugin}),
    do: gettext("The plugin {$name}", name: PlainWords.plugin(plugin))

  defp came_from(%{source: :global}), do: gettext("A master, for every site")
  defp came_from(%{source: :site}), do: gettext("This site")

  defp kept_for(nil), do: gettext("Every workflow it reaches")

  defp kept_for(%{who: :projects, names: []}),
    do: gettext("Workflows of projects that are gone, so none can start to")

  defp kept_for(%{who: :projects, names: names}),
    do: gettext("Workflows of {$projects}", projects: Enum.join(names, ", "))

  defp kept_for(%{who: :owner, names: []}),
    do: gettext("Workflows of a person who is gone, so none can start to")

  defp kept_for(%{who: :owner, names: [name]}),
    do: gettext("Workflows {$name} owns", name: name)

  defp sent(skill) do
    [
      %{
        title: gettext("With every call of a step that names it: SKILL.md"),
        note:
          gettext("{$n} tokens of rules, with its name and description",
            n: Localized.number(skill.call_tokens)
          ),
        tone: :ok
      },
      %{
        title: gettext("Only when the model asks for one SKILL.md names: the other files"),
        note: others(skill),
        tone: :info
      },
      %{
        title: gettext("While it is off: nothing"),
        note: gettext("Its steps go on without its rules, and the run's record says it was off."),
        tone: :mute
      }
    ]
  end

  defp others(%{files: files}) when files < 2, do: gettext("This skill has no other file")

  defp others(skill),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 more file, {$tokens} tokens. A call reads at most 3}}\n* {{{$count} more files, {$tokens} tokens. A call reads at most 3}}",
        count: skill.files - 1,
        tokens: Localized.number(skill.tokens - skill.call_tokens)
      )

  defp standing do
    [
      %{
        title: gettext("First the step's own instructions, then its skills"),
        note:
          gettext(
            "Each skill stands between its own marks, with its name, so the two are never mixed."
          ),
        tone: :info
      },
      %{
        title: gettext("Both are instructions a person with the right to write them gave"),
        note:
          gettext(
            "If they disagree nothing decides for the model. Keep a rule in one of the two places."
          ),
        tone: :warn
      },
      %{
        title: gettext("What a run reads belongs to neither"),
        note:
          gettext(
            "A post, a comment or a page goes in the step's question, between its own marks, as data."
          ),
        tone: :mute
      }
    ]
  end

  attr(:uses, :list, required: true)
  attr(:fresh, :list, required: true)
  attr(:off?, :boolean, required: true)

  defp lately(assigns) do
    assigns = assign(assigns, :cols, @lately_cols)

    ~H"""
    <Components.block
      title={gettext("Where it loaded lately")}
      sub={gettext("Each time a step that names it asked its model.")}
      span={5}
      testid="skill-lately"
    >
      <Components.list_head :if={@uses != []} cols={@cols}>
        <span>{gettext("Time")}</span>
        <span>{gettext("Step")}</span>
        <span>{gettext("It")}</span>
      </Components.list_head>
      <.link
        :for={use <- @uses}
        navigate={Routes.run_path(use.run_id, step: use.step_id)}
        class={[
          "mk-row grid items-center gap-3 border-b border-[#f0efea] px-5 py-[11px] text-inherit no-underline",
          @cols,
          use.id in @fresh && "mk-in"
        ]}
        data-testid="skill-use"
      >
        <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>
          {WorkflowParts.ago(use.inserted_at)}
        </span>
        <span class="min-w-0">
          <span class="block truncate text-[12.5px] font-bold text-[#17161a]">
            {use.step_name || use.step_id}
          </span>
          <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("{$workflow} · version {$n :number}",
              workflow: use.workflow_name || "—",
              n: use.version
            )}
          </span>
        </span>
        <span><Frame.pill tone={use_tone(use.state)} label={use_text(use.state)} /></span>
      </.link>
      <Components.list_state
        :if={@uses == []}
        status={:empty}
        title={if @off?, do: gettext("It is off"), else: gettext("No run has used it yet")}
        text={
          if @off?,
            do: gettext("Nothing loads a skill that is turned off."),
            else: gettext("Its first run shows here at once.")
        }
        testid="skill-lately-empty"
      />
    </Components.block>
    """
  end

  defp use_tone(:loaded), do: :ok
  defp use_tone(_not_loaded), do: :mute
  defp use_text(:loaded), do: gettext("loaded")
  defp use_text(:not_needed), do: gettext("not needed")
  defp use_text(:off), do: gettext("off")

  ## Files

  @doc "The files a step's model gets; a press opens one."
  attr(:skill, :map, required: true)
  attr(:files, :list, required: true)

  def files(assigns) do
    assigns = assign(assigns, cols: @file_cols, limits: Skills.limits())

    ~H"""
    <Components.block
      title={gettext("Its files")}
      sub={
        gettext(
          "SKILL.md is always sent. The model may ask for another only when SKILL.md names it. Press a file to read it."
        )
      }
      testid="skill-files"
    >
      <:actions :if={@skill.editable?}>
        <.upload_button skill={@skill} testid="skill-files-upload" />
      </:actions>
      <div class={["max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}>
        <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
          <span>{gettext("File")}</span>
          <span>{gettext("What it holds")}</span>
          <span>{gettext("Kind")}</span>
          <span class="text-right">{gettext("Size")}</span>
          <span>{gettext("Loads")}</span>
        </Components.list_head>
        <button
          :for={file <- @files}
          type="button"
          phx-click="file"
          phx-value-path={file.path}
          class={[
            "mk-row grid w-full cursor-pointer items-center gap-3 border-0 border-b border-solid border-[#f0efea] bg-white px-5 py-[11px] text-left text-inherit",
            @cols,
            Components.card_mode(:row)
          ]}
          data-testid="skill-file"
          data-path={file.path}
        >
          <span class={["min-w-0", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("File")}</Components.card_label>
            <span class={[
              "block max-w-full truncate text-[12.5px] font-bold text-[#17161a]",
              Components.mono_font()
            ]}>
              {file.path}
            </span>
          </span>
          <span class={["min-w-0", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("What it holds")}</Components.card_label>
            <span class="block max-w-full truncate text-xs font-medium text-[#3a382f]">
              {file.about}
            </span>
          </span>
          <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("Kind")}</Components.card_label>
            {kind(file.kind)}
          </span>
          <span class={[
            "text-right text-xs text-[#17161a]",
            Components.mono_font(),
            Components.card_mode(:cell)
          ]}>
            <Components.card_label>{gettext("Size")}</Components.card_label>
            {gettext("{$n} tokens", n: Localized.number(file.tokens))}
          </span>
          <span class={Components.card_mode(:cell)}>
            <Components.card_label>{gettext("Loads")}</Components.card_label>
            <Frame.pill tone={loads_tone(file.loads)} label={loads(file.loads)} />
          </span>
        </button>
      </div>
      <p class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]" data-testid="skill-files-foot">
        {gettext(
          "A folder holds at most {$files :number} files and {$kb :number} KB. Scripts are text here: nothing runs them.",
          files: @limits.files,
          kb: div(@limits.bytes, 1000)
        )}
      </p>
    </Components.block>
    """
  end

  @doc "The name of a file's kind."
  @spec kind(atom()) :: String.t()
  def kind(:instructions), do: gettext("Instructions")
  def kind(:reference), do: gettext("Reference")
  def kind(:example), do: gettext("Example")
  def kind(:script), do: gettext("Script")
  def kind(kind), do: to_string(kind)

  @doc "When a file is sent, in words."
  @spec loads(atom()) :: String.t()
  def loads(:always), do: gettext("with every call")
  def loads(:asked), do: gettext("when the model asks")
  def loads(:never), do: gettext("never: not in SKILL.md")

  @doc "The tone of `loads/1`."
  @spec loads_tone(atom()) :: atom()
  def loads_tone(:always), do: :ok
  def loads_tone(:asked), do: :info
  def loads_tone(:never), do: :warn

  attr(:skill, :map, required: true)
  attr(:testid, :string, required: true)

  @doc "The button that opens the form of a new version, or of the draft that waits."
  def upload_button(assigns) do
    ~H"""
    <Components.action_button variant={:primary} icon="upload" phx-click="write" data-testid={@testid}>
      {write_label(@skill)}
    </Components.action_button>
    """
  end

  @doc "What the button of a new version says: a draft that waits is written over."
  @spec write_label(map()) :: String.t()
  def write_label(%{draft: nil}), do: gettext("Upload a new version")
  def write_label(_skill), do: gettext("Edit the draft")

  ## Versions

  @doc "Its versions, newest first, with what may be done with each."
  attr(:skill, :map, required: true)
  attr(:versions, :list, required: true)
  attr(:tried, :map, default: nil, doc: "where the draft stands with the examples")

  def versions(assigns) do
    ~H"""
    <Components.block
      title={gettext("Versions")}
      sub={
        gettext(
          "A run keeps the version it started with. The next run gets the live one. The examples of the workflows that use it try a new version before it goes live."
        )
      }
      testid="skill-versions"
    >
      <:actions :if={@skill.editable?}>
        <.upload_button skill={@skill} testid="skill-versions-upload" />
      </:actions>
      <div class="flex flex-col gap-2 px-5 pb-4">
        <.version :for={version <- @versions} version={version} skill={@skill} tried={@tried} />
        <.version :if={@skill.source == :plugin} version={plugin_version(@skill)} skill={@skill} />
      </div>
      <.more shown={length(@versions)} count={@skill.versions} testid="skill-versions-more" />
    </Components.block>
    """
  end

  @doc "The `versions` of `skill` as `{label, number}`, newest first; a plugin's skill has the one."
  @spec version_options(map(), [map()]) :: [{String.t(), String.t()}]
  def version_options(%{source: :plugin} = skill, _none),
    do: version_options(skill.source, [plugin_version(skill)])

  def version_options(_skill, versions),
    do: for(version <- versions, do: {version_title(version), to_string(version.number)})

  defp plugin_version(skill),
    do: %{number: 1, state: :live, note: skill.plugin, by_name: nil, copy_of: nil, live_at: nil}

  attr(:version, :map, required: true)
  attr(:skill, :map, required: true)
  attr(:tried, :map, default: nil)

  defp version(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-start gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
      data-testid="skill-version"
      data-number={@version.number}
      data-state={@version.state}
    >
      <span class={[
        "mt-[5px] size-2 flex-none rounded-full",
        MishkaAutomationWeb.Design.tone(version_tone(@version.state)).dot
      ]}></span>
      <span class="min-w-0 flex-[1_1_200px]">
        <span class="block text-[12.5px] font-bold text-[#17161a]">
          {version_title(@version)}
        </span>
        <span class="block text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]">
          {version_note(@version)}
        </span>
        <span
          :if={examples(@version, @tried)}
          class="block text-[11.5px] font-semibold text-[#5c5a54] [overflow-wrap:anywhere]"
          data-testid="skill-version-examples"
        >
          {examples(@version, @tried)}
        </span>
      </span>
      <span class="flex flex-wrap gap-2">
        <.press event="show" version={@version}>{gettext("What is in it")}</.press>
        <.press :if={compared(@version, @skill)} event="compare" version={@version}>
          {gettext("Compare")}
        </.press>
        <.press
          :if={@skill.editable? and @version.state == :draft}
          event="go_live"
          version={@version}
          tone="border-[#cfe9dc]! text-[#177a53]!"
        >
          {gettext("Make it live")}
        </.press>
        <.press
          :if={@skill.editable? and @version.state == :draft and @skill.live != nil}
          event="discard"
          version={@version}
          tone="border-[#f0d5dc]! text-[#a23a52]!"
        >
          {gettext("Discard")}
        </.press>
        <.press
          :if={@skill.editable? and @version.state == :replaced}
          event="go_back"
          version={@version}
        >
          {gettext("Go back to it")}
        </.press>
      </span>
    </div>
    """
  end

  # A draft says where the examples are with it now, an older version what they said as it went live.
  defp examples(%{state: :draft}, %{state: :to_try}),
    do: gettext("Examples: not tried yet")

  defp examples(%{state: :draft}, %{state: state, parts: parts})
       when state in [:waits, :running] do
    runs = for %{look: %{run: %{} = run}} <- parts, do: run

    gettext("Examples: {$done} of {$of} answered",
      done: Enum.sum_by(runs, & &1.done),
      of: Enum.sum_by(parts, & &1.look.suite.cases_count)
    )
  end

  defp examples(%{state: :draft}, %{state: :tried} = tried),
    do: tried |> OnSkill.kept(%{}) |> said()

  defp examples(%{state: :draft}, _nothing), do: nil
  defp examples(%{evals: %{} = kept} = version, _tried), do: kept |> said() |> anyway(version)
  defp examples(_version, _tried), do: nil

  defp said(%{"cases" => _cases} = kept), do: said(kept["said"], Evals.passed(kept))
  defp said(%{"said" => _not_checked}), do: gettext("Examples: not checked")

  defp said("stop", counts), do: gettext("Examples: {$counts}. They stop it", counts: counts)
  defp said("warn", counts), do: gettext("Examples: {$counts}. Take a look", counts: counts)

  defp said("not_checked", counts),
    do: gettext("Examples: {$counts}. Not checked", counts: counts)

  defp said(_open, counts), do: gettext("Examples: {$counts}", counts: counts)

  defp anyway(said, %{evals: %{"anyway" => reason}, anyway_name: name}) when is_binary(name),
    do:
      gettext("{$said}. {$name} made it live anyway: {$reason}",
        said: said,
        name: name,
        reason: reason
      )

  defp anyway(said, %{evals: %{"anyway" => reason}}),
    do: gettext("{$said}. Live anyway: {$reason}", said: said, reason: reason)

  defp anyway(said, _version), do: said

  @doc "The drawer that makes the draft `number` live, with what the examples say of it."
  attr(:skill, :map, required: true)
  attr(:number, :integer, default: nil)
  attr(:round, :integer, required: true)
  attr(:workflows, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:ready?, :boolean, required: true)

  def live_drawer(assigns) do
    ~H"""
    <Windows.drawer
      id="skill-live-drawer"
      title={gettext("Make version {$n :number} live?", n: @number || 0)}
      sub={@skill.title}
      icon="upload"
      ui={MishkaAutomationWeb.UIAdapter}
    >
      <p
        class="mt-0 mb-3 text-[12.5px] font-medium leading-[1.5] text-[#5c5a54]"
        data-testid="skill-live-words"
      >
        {gettext(
          "{$named}. The next runs get the new rules, and a run that has started keeps the version it started with.",
          named: named(@workflows)
        )}
        {if @skill.live,
          do: gettext("Version {$n :number} is kept and you can go back to it.", n: @skill.live),
          else: gettext("Any AI step or Coding agent can name it from then on.")}
      </p>
      <.live_component
        :if={@number}
        module={MishkaAutomationWeb.Evals.SkillCheck}
        id={"skill-check-#{@round}"}
        skill={@skill.row}
        number={@number}
        current_user={@user}
        on_choice={fn choice -> send(self(), {:skill_choice, choice}) end}
      />
      <:actions>
        <Components.action_button
          phx-click={Windows.ask_close("skill-live-drawer")}
          data-testid="skill-live-close"
        >
          {gettext("Close")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          phx-click="do_live"
          disabled={!@ready?}
          data-testid="skill-live-go"
        >
          {gettext("Make it live")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  attr(:event, :string, required: true)
  attr(:version, :map, required: true)
  attr(:tone, :string, default: nil)
  slot(:inner_block, required: true)

  defp press(assigns) do
    ~H"""
    <Components.action_button
      phx-click={@event}
      phx-value-number={@version.number}
      class={["h-7! px-2.5! text-[11.5px]!", @tone]}
      data-testid={"skill-version-" <> String.replace(@event, "_", "-")}
    >
      {render_slot(@inner_block)}
    </Components.action_button>
    """
  end

  @doc "The versions a Compare of `version` sets side by side: `{older, newer}` with the live one, nil for the live one itself."
  @spec compared(map(), map()) :: {pos_integer(), pos_integer()} | nil
  def compared(%{number: number}, %{live: live}) when is_nil(live) or number == live, do: nil
  def compared(%{number: number}, %{live: live}), do: {min(number, live), max(number, live)}

  defp version_tone(:live), do: :ok
  defp version_tone(:draft), do: :info
  defp version_tone(:replaced), do: :mute

  defp version_title(%{state: :draft, number: number}),
    do: gettext("Version {$n :number}, draft", n: number)

  defp version_title(%{state: :live, number: number}),
    do: gettext("Version {$n :number}, live", n: number)

  defp version_title(%{number: number}), do: gettext("Version {$n :number}", n: number)

  defp version_note(version) do
    [
      version.note,
      version.copy_of && gettext("a copy of version {$n :number}", n: version.copy_of),
      when_live(version),
      version.by_name && gettext("by {$name}", name: version.by_name)
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp when_live(%{state: :live, live_at: %DateTime{} = at}),
    do: gettext("live since {$ago}", ago: WorkflowParts.ago(at))

  defp when_live(%{state: :replaced}), do: gettext("replaced, kept so you can go back")

  defp when_live(%{state: :draft, updated_at: at}),
    do: gettext("saved {$ago}", ago: WorkflowParts.ago(at))

  defp when_live(_version), do: nil

  attr(:shown, :integer, required: true)
  attr(:count, :integer, required: true)
  attr(:testid, :string, required: true)

  defp more(assigns) do
    ~H"""
    <div :if={@shown < @count} class="px-5 pb-4 text-center">
      <Components.action_button phx-click="more" data-testid={@testid}>
        {gettext("Show more")}
      </Components.action_button>
    </div>
    """
  end

  ## Used by

  @doc "The AI steps and Coding agents that name it, by workflow, each with the runs it loaded in."
  attr(:used, :map, required: true)
  attr(:workflows, :integer, required: true, doc: "how many workflows' steps are shown")
  attr(:sites?, :boolean, required: true)
  attr(:off?, :boolean, default: false)

  def used(assigns) do
    assigns = assign(assigns, :cols, @used_cols)

    ~H"""
    <Components.block
      title={gettext("Used by")}
      sub={
        gettext("The AI steps and Coding agents that name this skill, in the workflows changed last.")
      }
      testid="skill-used"
    >
      <div
        :if={@used.steps != []}
        class={["max-[980px]:px-5 max-[980px]:pt-1", Components.card_mode(:frame)]}
      >
        <Components.list_head cols={@cols} class={Components.card_mode(:head)}>
          <span>{gettext("Step")}</span>
          <span>{gettext("In")}</span>
          <span>{gettext("Kind")}</span>
          <span class="text-right">{gettext("Loaded in")}</span>
        </Components.list_head>
        <.link
          :for={step <- @used.steps}
          navigate={Routes.workflow_path(step.workflow_id)}
          class={[
            "mk-row grid items-center gap-3 border-b border-[#f0efea] bg-white px-5 py-[11px] text-inherit no-underline",
            @cols,
            Components.card_mode(:row)
          ]}
          data-testid="skill-used-row"
        >
          <span class={["min-w-0", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("Step")}</Components.card_label>
            <span class="block max-w-full truncate text-[12.5px] font-bold text-[#17161a]">
              {step.step}
            </span>
          </span>
          <span class={["min-w-0", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("In")}</Components.card_label>
            <span class="block max-w-full truncate text-xs font-medium text-[#3a382f]">
              {step.workflow}
            </span>
            <span
              :if={@sites? and step.site}
              class="block max-w-full truncate text-[11.5px] font-medium text-[#6f6d68]"
            >
              {step.site}
            </span>
          </span>
          <span class={["text-xs font-medium text-[#5c5a54]", Components.card_mode(:cell)]}>
            <Components.card_label>{gettext("Kind")}</Components.card_label>
            {PlainWords.step_type(step.type)}{if step.draft_only?, do: gettext(", in a draft")}
          </span>
          <span class={[
            "text-right text-xs text-[#17161a]",
            Components.mono_font(),
            Components.card_mode(:cell)
          ]}>
            <Components.card_label>{gettext("Loaded in")}</Components.card_label>
            {share(step, @off?)}
          </span>
        </.link>
      </div>
      <Components.list_state
        :if={@used.steps == []}
        status={:empty}
        title={gettext("Nothing uses it yet")}
        text={
          gettext(
            "Add it to an AI step or a Coding agent in the builder. It costs nothing until then."
          )
        }
        testid="skill-used-empty"
      />
      <p :if={@used.steps != []} class="m-0 px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext("The steps of {$n :number} of {$count :number} workflows.",
          n: min(@workflows, @used.count),
          count: @used.count
        )}
      </p>
      <.more shown={@workflows} count={@used.count} testid="skill-used-more" />
    </Components.block>
    """
  end

  defp share(_step, true), do: gettext("none, it is off")
  defp share(%{share: nil}, false), do: gettext("no run yet")
  defp share(%{share: share}, false), do: gettext("{$n :number}% of its runs", n: share)

  ## The drawers

  @doc "One file as the drawer shows it."
  attr(:file, :map, required: true)

  def file(assigns) do
    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="skill-file-open">
      <Components.drawer_rows rows={[
        {gettext("Kind"), kind(@file.kind)},
        {gettext("Size"), gettext("{$n} tokens", n: Localized.number(@file.tokens))},
        {gettext("Loads"), loads(@file.loads)}
      ]} />
      <Components.drawer_section title={gettext("The file")}>
        <Components.drawer_code id="skill-file-copy" title={@file.path} code={@file.text} />
      </Components.drawer_section>
    </div>
    """
  end

  @doc "Every file of one version as the drawer shows it."
  attr(:files, :list, required: true)

  def version_files(assigns) do
    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="skill-version-open">
      <Components.drawer_section :for={{file, at} <- Enum.with_index(@files)} title={file.path}>
        <Components.drawer_code
          id={"skill-version-copy-#{at}"}
          title={loads(file.loads)}
          code={file.text}
        />
      </Components.drawer_section>
    </div>
    """
  end

  @doc """
  What changed between two versions, a file at a time (`MishkaAutomation.Skills.Page.compare/3`), under what the
  examples of the workflows that use the skill said of each (`versions`, the older first).
  """
  attr(:changes, :list, required: true)
  attr(:versions, :list, required: true)
  attr(:tried, :map, default: nil)

  def changes(assigns) do
    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="skill-compare">
      <Components.drawer_section title={gettext("What the examples said")}>
        <div
          :for={version <- @versions}
          class="mt-1.5 text-[12.5px]"
          data-testid="skill-compare-evals"
          data-number={version.number}
        >
          <span class="block font-bold text-[#17161a]">{version_title(version)}</span>
          <span class="block text-[#3a382f] [overflow-wrap:anywhere]">
            {examples(version, @tried) || gettext("Examples: none were asked for this version")}
          </span>
        </div>
      </Components.drawer_section>
      <Components.drawer_section :for={change <- @changes} title={change.path}>
        <Components.drawer_lines :if={change.lines != []} lines={change.lines} />
        <Components.drawer_note :if={change.lines == []}>
          {change_text(change.state)}
        </Components.drawer_note>
      </Components.drawer_section>
    </div>
    """
  end

  @doc "The two answers of a test side by side (`MishkaAutomation.Skills.Trial.run/3`), nil while they are awaited."
  attr(:tried, :map, required: true)

  def trial(%{tried: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-3" data-testid="skill-trial-waits">
      <Components.drawer_note tone={:info}>
        {gettext("Running. The model is asked twice, once with each. This can take a minute.")}
      </Components.drawer_note>
      <Components.list_state status={:loading} rows={3} />
    </div>
    """
  end

  def trial(assigns) do
    ~H"""
    <div class="flex flex-col gap-[18px]" data-testid="skill-trial">
      <Components.drawer_section :for={side <- @tried.sides} title={side_title(side)}>
        <div data-testid="skill-trial-side" data-version={side.version || "none"}>
          <p
            :if={side.text}
            class="m-0 whitespace-pre-wrap rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-[12.5px] leading-[1.55] text-[#17161a] [overflow-wrap:anywhere]"
            data-testid="skill-trial-answer"
            phx-no-format
          >{side.text}</p>
          <p :if={side.text} class="m-0 mt-1.5 text-[11.5px] font-medium text-[#6f6d68]">
            {side_note(side)}
          </p>
          <AnsweredBy.line
            :if={side.wrote}
            id={"skill-trial-by-#{side.version || "none"}"}
            by={side.wrote.by}
            at={side.wrote.at}
            cost={side.wrote.cost}
            places={4}
            site_id={@tried.site_id}
            testid="skill-trial-by"
          />
          <Components.drawer_note :if={side.error} tone={:warn}>{side.error}</Components.drawer_note>
        </div>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("The work")}>
        <Components.drawer_code id="skill-trial-work" code={@tried.text} />
      </Components.drawer_section>
      <Components.drawer_note testid="skill-trial-cost">
        {trial_cost(@tried.sides)}
      </Components.drawer_note>
    </div>
    """
  end

  defp side_title(%{version: nil}), do: gettext("Without the skill")

  defp side_title(%{version: number}),
    do: gettext("With version {$n :number}", n: number)

  defp side_note(side) do
    files =
      if side.files != [], do: gettext("it read {$files}", files: Enum.join(side.files, ", "))

    [
      gettext("{$n} tokens", n: Localized.number(side.tokens)),
      files
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp trial_cost(sides) do
    cost = Enum.reduce(sides, Decimal.new(0), &Decimal.add(dollars(&1.cost), &2))
    unpriced = Enum.sum_by(sides, & &1.unpriced)

    case Decimal.gt?(cost, 0) or unpriced == 0 do
      true ->
        gettext(
          "The test cost {$cost}, from the site's budget. It is not counted as a run, and its answers are not kept.",
          cost: Words.cost(cost, unpriced, 4)
        )

      false ->
        gettext(
          "The test has no known price, so the site's budget does not count it. It is not counted as a run, and its answers are not kept."
        )
    end
  end

  defp dollars(nil), do: Decimal.new(0)
  defp dollars(cost) when is_float(cost), do: Decimal.from_float(cost)
  defp dollars(cost), do: Decimal.new(cost)

  defp change_text(:same), do: gettext("Unchanged.")
  defp change_text(:changed), do: gettext("Unchanged.")
  defp change_text(:added), do: gettext("New in the later version.")
  defp change_text(:removed), do: gettext("Not in the later version.")
  defp change_text(:long), do: gettext("Changed. It is too long to compare line by line.")
end
