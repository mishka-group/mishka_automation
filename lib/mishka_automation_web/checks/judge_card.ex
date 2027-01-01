# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.JudgeCard do
  @moduledoc """
  "Rules for a judge" (#333, design board Checks): the model that writes beside the one that judges, never
  the same, what always holds for a judge, and how far this one may be trusted: for each rule it read
  marked answers for, how many good ones it accepted and how many bad ones it caught, and what it still
  needs before its word may stop anything (`MishkaAutomation.Evals.Bench`).

  For a master who shows every site it has one row a site with who writes and who judges there, ten at a time and
  searched by their names, each with its own "Change"; the name of a site keeps the tab to it, where the rest stands.

  A section of the tab Checks (`MishkaAutomationWeb.Checks.Section`). "Change"
  (`MishkaAutomation.Evals.Page.JudgeForm`) shows for a person who may set both the models and Automation's
  settings.

  ## Test ids

  `checks-judge`, `checks-judge-writer`, `checks-judge-model`, `checks-judge-change`,
  `checks-judge-read` (one a rule, `data-state` `counts` or `warns`) with `checks-judge-mark`, `checks-judge-apart` (one a
  marked answer the judge read otherwise, for who holds all of Automation), `checks-judge-suite`,
  `checks-judge-window`, `checks-judge-save`, `checks-judge-error`; for every site each `checks-judge-site`
  (`data-site`) with `checks-judge-site-open` and `checks-judge-change`, and `checks-judge-more`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Bench
  alias MishkaAutomation.Evals.Page.JudgeForm
  alias MishkaAutomation.Evals.Record
  alias MishkaAutomation.{Meanwhile, Scope}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Checks.{Find, Section}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Layouts.SiteSwitcher
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @window "checks-judge-window"
  @shown 4
  @apart 3
  # How many sites are shown at once.
  @sites 10

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       bench: nil,
       every: nil,
       most: @sites,
       words: nil,
       find_round: System.unique_integer([:positive]),
       failed?: false,
       refresh_due: nil,
       form: nil,
       setter: nil,
       round: 0
     )}
  end

  @doc "The topics that move it: the site's evals and its models' jobs."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: Topics.evals(site_id) ++ ["automation:model_job:#{site_id}:created"]

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, may?: may?(context), reads?: reads?(context))
      |> first()

    {:ok, new_socket}
  end

  defp may?(%{actor: actor}), do: holds?(actor, "admin:dashboard:automation:settings")

  # The marked answers are of any workflow of the site, so they are read as their suite is
  # (`MishkaAutomation.AI.Evals.Marks`).
  defp reads?(%{actor: actor}), do: holds?(actor, "admin:dashboard:automation:*")

  defp holds?(actor, permission),
    do: AccessPermissions.match?(actor, %{}, permissions: [permission])

  defp first(%{assigns: %{started?: true}} = socket), do: socket

  defp first(socket) do
    case connected?(socket) do
      true -> socket |> assign(started?: true) |> Refresh.refresh(&read/1, now: true)
      false -> socket
    end
  end

  defp read(%{assigns: %{context: %{site_id: nil, actor: actor}, most: most, words: words}}) do
    fn ->
      term = words || ""
      ids = SiteSwitcher.search_ids(term, actor, Routes.checks_path())
      page = SiteSwitcher.page(term, nil, 0, most, ids)
      set = page.sites |> Enum.map(& &1.id) |> Bench.across()

      sites =
        for %{id: id, name: name} <- page.sites, do: Map.merge(set[id], %{id: id, name: name})

      %{every: %{sites: sites, more?: page.more?}}
    end
  end

  defp read(%{assigns: %{context: %{site_id: site_id}}}),
    do: fn -> %{bench: Bench.of(site_id)} end

  defp heard(%{assigns: %{context: %{site_id: site_id}}} = socket, {:moved, topics}) do
    case Section.moved?(topics, &topics/1, site_id) do
      true -> Refresh.refresh(socket, &read/1)
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, {:form_saved, :create, %JudgeForm{}}) do
    Section.window(:close, @window)
    socket |> assign(form: nil) |> Refresh.refresh(&read/1, now: true)
  end

  defp heard(%{assigns: %{every: %{}}} = socket, {:checks_find_judge, text}) do
    socket
    |> assign(words: Helpers.search_text(text), most: @sites)
    |> Refresh.refresh(&read/1, now: true)
  end

  defp heard(socket, {:form_cancelled, JudgeForm}) do
    Section.window(:close, @window)
    assign(socket, form: nil)
  end

  defp heard(socket, _message), do: socket

  @impl true
  def handle_async(:refresh, {:ok, read}, socket) do
    new_socket = socket |> assign(read) |> assign(failed?: false) |> Refresh.refreshed(&read/1)
    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket) do
    new_socket =
      socket
      |> assign(failed?: is_nil(socket.assigns.bench) and is_nil(socket.assigns.every))
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  @impl true
  def handle_event("retry", _params, socket) do
    new_socket = socket |> assign(failed?: false) |> Refresh.refresh(&read/1, now: true)
    {:noreply, new_socket}
  end

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:most, &(&1 + @sites)) |> Refresh.refresh(&read/1, now: true)}

  def handle_event("judge_change", _params, %{assigns: %{may?: true, bench: %{}}} = socket) do
    %{bench: bench, context: %{site_id: site_id, actor: actor}} = socket.assigns
    {:noreply, change(socket, bench, site_id, actor)}
  end

  # On the row's own site, with its rules read now.
  def handle_event(
        "judge_change",
        %{"site" => site},
        %{assigns: %{may?: true, every: %{}}} = socket
      ) do
    site_id = Helpers.uuid(site)

    case Scope.at(socket.assigns.context.actor, site_id) do
      nil -> {:noreply, socket}
      there -> {:noreply, change(socket, Bench.of(site_id), site_id, there)}
    end
  end

  def handle_event("judge_change", _params, socket), do: {:noreply, socket}

  defp change(%{assigns: %{round: round}} = socket, bench, site_id, actor) do
    kept = JudgeForm.kept(bench.judge_id, bench.fallback_id, bench.rules)

    form =
      Map.merge(kept, %{
        models: site_id |> Providers.list() |> Providers.job_models(),
        opened: Meanwhile.opened(kept)
      })

    Section.window(:open, @window)
    assign(socket, form: form, setter: actor, round: round + 1)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, shown: @shown, apart: @apart, window: @window)

    ~H"""
    <div>
      <Section.card id="judge" data-testid="checks-judge">
        <Section.head title={gettext("Rules for a judge")}>
          <:sub>{gettext("A model may grade work, never its own.")}</:sub>
          <Components.action_button
            :if={@may? and @bench}
            icon="edit"
            phx-click="judge_change"
            phx-target={@myself}
            data-testid="checks-judge-change"
          >
            {(@bench.judge && gettext("Change")) || gettext("Set a judge")}
          </Components.action_button>
        </Section.head>

        <Section.failed
          :if={@failed?}
          title={gettext("The rules for a judge could not be read")}
          target={@myself}
          testid="checks-judge-error"
        />
        <.sites
          :if={!@failed? and @context.all_sites}
          every={@every}
          words={@words}
          round={@find_round}
          context={@context}
          may?={@may?}
          myself={@myself}
        />
        <div
          :if={!@failed? and !@context.all_sites}
          aria-busy={is_nil(@bench) && "true"}
        >
          <div class="mt-3.5 grid grid-cols-[minmax(0,1fr)_34px_minmax(0,1fr)] items-center gap-2">
            <.model
              label={gettext("Writer")}
              name={@bench && (@bench.writer || gettext("Not set"))}
              does={gettext("writes the answer")}
              testid="checks-judge-writer"
            />
            <span
              class={[
                "flex h-[34px] w-[34px] items-center justify-center rounded-full bg-[#17161a] text-base font-semibold text-white",
                Components.space_font()
              ]}
              aria-hidden="true"
            >
              ≠
            </span>
            <.model
              label={gettext("Judge")}
              name={@bench && (@bench.judge || gettext("Not set"))}
              does={gettext("grades the result")}
              judge?
              testid="checks-judge-model"
            />
          </div>

          <ul class="m-0 mt-3.5 flex list-none flex-col gap-[9px] p-0">
            <li :for={rule <- rules()} class="flex items-start gap-2.5">
              <span class={[
                "flex h-[26px] w-[26px] flex-none items-center justify-center rounded-lg",
                rule.tone
              ]}>
                <Components.glyph name={rule.icon} size={13} />
              </span>
              <span class="min-w-0">
                <span class="block text-[12.5px] font-bold text-[#17161a]">{rule.says}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{rule.why}</span>
              </span>
            </li>
          </ul>

          <section :if={@bench} class="mt-4 border-t border-[#ecebe6] pt-3.5">
            <h3 class="m-0 text-[12.5px] font-bold text-[#17161a]">
              {gettext("Does it agree with your people?")}
            </h3>
            <p :if={@bench.read == []} class="mb-0 mt-1 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext(
                "Not checked yet, so it only warns. Mark a few runs as good or not good, and write a rule for what was wrong."
              )}
            </p>
            <ul class="m-0 mt-2 flex list-none flex-col gap-2.5 p-0">
              <li
                :for={read <- Enum.take(@bench.read, @shown)}
                data-testid="checks-judge-read"
                data-state={(read.missing && "warns") || "counts"}
              >
                <span class="flex items-start justify-between gap-2">
                  <span class="min-w-0 text-[12px] font-semibold text-[#3a382f] [overflow-wrap:anywhere]">{read.rule}</span>
                  <span class={[
                    "flex-none rounded-full px-2 py-0.5 text-[10.5px] font-bold",
                    (read.missing && "bg-[#fdf3dc] text-[#8a5a00]") || "bg-[#edf7f1] text-[#177a53]"
                  ]}>
                    {(read.missing && gettext("only warns")) || gettext("counts")}
                  </span>
                </span>
                <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
                  {said(read)}
                  <.link
                    :if={read.missing && @reads?}
                    navigate={Routes.evals_path()}
                    class="font-bold text-[#4f4bcc] no-underline hover:underline"
                    title={gettext("Open the eval set of a workflow and press Read your runs")}
                    data-testid="checks-judge-mark"
                  >
                    {gettext("Mark more answers")}
                  </.link>
                </span>
                <.apart
                  :for={one <- if(@reads?, do: Enum.take(read.disagreed, @apart), else: [])}
                  one={one}
                  suite_id={@bench.suite_id}
                />
              </li>
            </ul>
          </section>

          <div class="mt-3.5 flex flex-wrap gap-3.5 text-[12px] font-bold">
            <.link
              :if={@reads? && @bench && @bench.suite_id}
              navigate={Routes.eval_suite_path(@bench.suite_id)}
              class="text-[#4f4bcc] no-underline"
              data-testid="checks-judge-suite"
            >
              {gettext("The suite that proves the judge")}
            </.link>
            <.link navigate={Routes.settings_path("models")} class="text-[#4f4bcc] no-underline">
              {gettext("Models")}
            </.link>
          </div>
        </div>
      </Section.card>

      <UIAdapter.window
        :if={@form}
        id={@window}
        icon="spark"
        title={gettext("Rules for a judge")}
        sub={judges_for(@setter, @context)}
        request_close={Windows.ask_close(@window)}
        class="sm:w-[min(700px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"checks-judge-form-#{@round}"}
          resource={JudgeForm}
          current_user={@setter}
          submit={:external}
          notify_dirty
          defaults={@form}
        />
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("A new judge runs the suite \"Checks and judges\" first.")}
          </span>
          <Components.action_button phx-click={Windows.ask_close(@window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={"checks-judge-form-#{@round}-form"}
            phx-disable-with={gettext("Saving…")}
            data-testid="checks-judge-save"
          >
            {gettext("Save the rules")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end

  defp judges_for(%{site_id: site_id}, %{site_id: site_id}),
    do: gettext("Who judges, and from when its word counts.")

  defp judges_for(%{site_id: site_id}, _every_site),
    do:
      gettext("Who judges on {$site}, and from when its word counts.",
        site: Knowledge.site_name(site_id)
      )

  attr(:every, :any, required: true, doc: "the sites, nil while they are read")
  attr(:words, :string, default: nil)
  attr(:round, :integer, required: true)
  attr(:context, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  # Who writes and who judges on each site.
  defp sites(assigns) do
    ~H"""
    <div class="mt-3" aria-busy={is_nil(@every) && "true"}>
      <Find.box
        :if={@words || (@every && @every.more?)}
        of={:judges}
        q={@words}
        round={@round}
        user={@context.actor}
      />
      <span :if={is_nil(@every)} class="mk-late mk-skel block h-24 rounded-lg"></span>
      <p
        :if={@every && @every.sites == []}
        class="m-0 mt-2 text-[12.5px] font-medium text-[#5c5a54]"
      >
        {gettext("No site has \"{$words}\" in its name.", words: @words || "")}
      </p>
      <ul :if={@every} class="m-0 flex list-none flex-col p-0">
        <li
          :for={site <- @every.sites}
          class="flex flex-wrap items-center justify-between gap-x-3 gap-y-2 border-t border-[#f0efea] py-2.5 first:border-t-0"
          data-testid="checks-judge-site"
          data-site={site.id}
        >
          <span class="min-w-0 flex-[1_1_180px]">
            <.link
              patch={Section.path(@context, %{"site" => site.id})}
              title={gettext("Show this site alone, with how far its judge may be trusted")}
              class="inline-flex max-w-full text-[13px] font-bold text-[#17161a] no-underline hover:underline max-[640px]:min-h-11 max-[640px]:items-center"
              data-testid="checks-judge-site-open"
            >
              <span class="truncate">{site.name}</span>
            </.link>
            <span class="block text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]">
              {gettext("Writer: {$writer} · Judge: {$judge}",
                writer: site.writer || gettext("Not set"),
                judge: site.judge || gettext("Not set")
              )}
            </span>
          </span>
          <Components.action_button
            :if={@may?}
            phx-click="judge_change"
            phx-value-site={site.id}
            phx-target={@myself}
            aria-label={gettext("Change the judge of {$site}", site: site.name)}
            data-testid="checks-judge-change"
          >
            {(site.judge && gettext("Change")) || gettext("Set a judge")}
          </Components.action_button>
        </li>
      </ul>
      <Components.action_button
        :if={@every && @every.more?}
        class="mt-2"
        phx-click="more"
        phx-target={@myself}
        data-testid="checks-judge-more"
      >
        {gettext("Show more sites")}
      </Components.action_button>
    </div>
    """
  end

  attr(:label, :string, required: true)
  attr(:name, :string, required: true)
  attr(:does, :string, required: true)
  attr(:judge?, :boolean, default: false)
  attr(:testid, :string, required: true)

  defp model(assigns) do
    ~H"""
    <div
      class={[
        "min-w-0 rounded-xl border p-3",
        (@judge? && "border-[#dcdbf5] bg-[#faf9ff]") || "border-[#ecebe6] bg-[#faf9f6]"
      ]}
      data-testid={@testid}
    >
      <div class={["text-[11px] font-bold", (@judge? && "text-[#4f4bcc]") || "text-[#6f6d68]"]}>
        {@label}
      </div>
      <div :if={@name} class="mt-1 text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
        {@name}
      </div>
      <div :if={!@name} class="mk-skel mt-1.5 h-4 w-24 rounded"></div>
      <div class="text-[11.5px] font-medium text-[#6f6d68]">{@does}</div>
    </div>
    """
  end

  attr(:one, :map, required: true)
  attr(:suite_id, :string, required: true)

  # What a person and the judge said of one marked answer, beside each other.
  defp apart(assigns) do
    ~H"""
    <.link
      navigate={Routes.eval_suite_path(@suite_id) <> "?case=#{@one.case_id}"}
      class="mt-1.5 block rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2.5 py-2 text-[11.5px] font-medium text-[#3a382f] no-underline [overflow-wrap:anywhere]"
      data-testid="checks-judge-apart"
    >
      <span class="block">
        <b>{(@one.person == "good" && gettext("Your people: good.")) ||
          gettext("Your people: not good.")}</b>
        {@one.said}
      </span>
      <span class="block"><b>{gettext("The judge:")}</b> {@one.judge}</span>
    </.link>
    """
  end

  # None read is not none marked: it says how many wait, and why.
  defp said(%{unread: %{count: count, why: why}}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{It did not read the answer your people marked for it. {$why}}}\n* {{It read none of the {$count} answers your people marked for it. {$why}}}",
        count: count,
        why: why
      )

  defp said(read) do
    counts =
      gettext(
        "It accepted {$accepted} of {$good} good answers and caught {$caught} of {$bad} bad ones.",
        accepted: read.counts.accepted,
        good: read.counts.good,
        caught: read.counts.caught,
        bad: read.counts.bad
      )

    counts <> " " <> (read.missing || enough(read.counts))
  end

  defp enough(counts),
    do: if(not Record.plenty?(counts), do: gettext("50 of each is a record you can rely on."))

  defp rules do
    [
      %{
        says: gettext("It sees only the result and what it was made from"),
        why: gettext("Not the prompt, not who wrote it."),
        icon: "eye",
        tone: "bg-[#eeedfb] text-[#4f4bcc]"
      },
      %{
        says: gettext("What it could not judge is \"no result\", never a pass"),
        why: gettext("An answer that cannot be told is left out of the counts and shown."),
        icon: "warn",
        tone: "bg-[#fbf0e3] text-[#8a5a00]"
      },
      %{
        says: gettext("It proves itself on your people's marks first"),
        why: gettext("Until it agreed with enough of them, it warns and stops nothing."),
        icon: "users",
        tone: "bg-[#fbeef1] text-[#a23a52]"
      },
      %{
        says: gettext("Plain code reads first"),
        why: gettext("The judge is asked only about an answer no rule failed."),
        icon: "check",
        tone: "bg-[#f2f1ec] text-[#5c5a54]"
      }
    ]
  end
end
