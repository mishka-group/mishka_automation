# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.ToDo do
  @moduledoc """
  What a workflow still needs before it is published (#56, the draft's box and the publish
  drawer): one item per thing, done or open, with the action that does it.

  Automation's own items, from the draft and its facts:

    * `steps`: "Add at least one step", done once the draft has a step (action `builder`);
    * `set_up`: "Its steps are set up", done when the draft builds (action `builder`);
    * `answers`: "Someone answers its cards", done when no step asks a person, or someone is
      named for each one that does;
    * `sandbox`: "Try it once in the sandbox", done once a sandbox run of it started (action
      `try`); left out when "Try it in the sandbox first" was turned off in the "New workflow"
      form (`sandbox_first?/1`).

  The AI part adds `models`, "Its AI steps have a model" (`MishkaAutomation.AI.Hooks.ToDo`). Eval
  cases and a check on every AI step come once they are kept.

  ## Another extension's items

  A plugin adds its own on the mishka_installer event `"automation:workflow:to_do"`, handed
  `%{workflow: workflow, items: items}` (the workflow with what `loads/0` reads):

      defmodule MyExtension.AutomationToDo do
        use MishkaInstaller.Event.Hook, event: "automation:workflow:to_do", initial: %{priority: 50}

        @impl true
        def call(%{workflow: workflow, items: items} = data) do
          item = %{key: "my_extension.seo", label: "Give it a page title", done: seo?(workflow)}
          {:reply, %{data | items: items ++ [item]}}
        end
      end

  An item a plugin hands that is not one (no key or label) is dropped and logged; a key that is
  already listed keeps the first one. `label` is marked with `gettext_noop/1` and translated where
  it is drawn.

  In the workflow editor an open item is a finding of its Audit
  (`MishkaAutomation.Builder.Publishing.findings/2`) that stops a publish: `rule` names its finding
  kind (its `key` when left out), so a `builder:audit:fixes` plugin can offer a fix for it, and
  `group` the heading it is listed under ("Before you publish" when left out), so an extension's
  items sit under its own heading:

      %{key: "my_extension.seo", label: "Give it a page title", done: false,
        rule: "seo_title", group: "Search"}

  An open item may also say why (`detail`) and where it is done: `action: "go"` with an `href`, a
  path of this site, and the button's words, `verb`; `see_href` and `see_verb` link to where a
  person reads why. `level: "warning"` still holds the publish and
  lets the Preview try the draft; the default, `"error"`, stops both. `places` pins it on the
  steps it is about, one finding for each: `%{node: step_id, field: "model", message: ...,
  detail: ..., suggestion: ...}`, all but `node` optional and in the reader's language.

  ## Telemetry

    * `[:mishka_cms, :automation_to_do, :listed]` each time a workflow's list is made, with the
      measurements `:total` and `:open`, and the metadata `:workflow_id`.
  """

  use GuardedStruct
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Plugins
  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Readable

  @event MishkaAutomation.Events.workflow_to_do()
  @listed [:mishka_cms, :automation_to_do, :listed]

  guardedstruct do
    field(:key, String.t(), enforce: true, derives: "sanitize(trim) validate(string, not_empty)")

    field(:label, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty)"
    )

    field(:done, boolean(), default: false, derives: "validate(boolean)")
    field(:action, String.t(), derives: "validate(optional=[string, max_len=40])")

    field(:rule, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc: "The Audit's finding kind for this item; its `key` when empty."
    )

    field(:group, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc:
        "The heading the Audit lists it under, marked with `gettext_noop/1`; \"Before you publish\" when empty."
    )

    field(:detail, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=2000])",
      doc: "Why it is open, in a sentence, already in the reader's language."
    )

    field(:href, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=500, regex=^/[A-Za-z0-9_]])",
      doc: "Where it is done, for `action: \"go\"`: a path of this site."
    )

    field(:verb, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=60])",
      doc: "The words of the button to `href`, marked with `gettext_noop/1`."
    )

    field(:see_href, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=500, regex=^/[A-Za-z0-9_]])",
      doc: "Where a person reads why it is open: a path of this site, a link beside `detail`."
    )

    field(:see_verb, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=60])",
      doc: "The words of the link to `see_href`, marked with `gettext_noop/1`."
    )

    field(:level, String.t(),
      default: "error",
      derives: "validate(enum=String[error::warning])",
      doc: "Its finding's level: both hold the publish, `error` stops the Preview too."
    )

    sub_field :places, list(struct()), structs: true, default: [] do
      field(:node, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:field, String.t(), derives: "validate(optional=[string, max_len=80])")
      field(:message, String.t(), derives: "validate(optional=[string, max_len=200])")
      field(:detail, String.t(), derives: "validate(optional=[string, max_len=2000])")
      field(:suggestion, String.t(), derives: "validate(optional=[string, max_len=500])")
    end
  end

  @doc "The mishka_installer event a plugin adds its items on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The telemetry event of a list made, see the moduledoc."
  @spec listed_event() :: [atom()]
  def listed_event, do: @listed

  @doc "What a workflow is read with before `items/1`."
  @spec loads() :: [atom()]
  def loads, do: [:site_id, :draft, :draft_problems, :tried_in_sandbox]

  @doc "The items of `workflow`, Automation's first, then every plugin's (see the moduledoc)."
  @spec items(map()) :: [t()]
  def items(workflow) do
    own = own(workflow)

    handed =
      case MishkaInstaller.Event.Hook.call(@event, %{workflow: workflow, items: own}) do
        %{items: items} when is_list(items) -> items
        _nothing -> own
      end

    items =
      handed
      |> Enum.flat_map(&built/1)
      |> Enum.uniq_by(& &1.key)

    :telemetry.execute(
      @listed,
      %{total: length(items), open: Enum.count(items, &(not &1.done))},
      %{workflow_id: Map.get(workflow, :id)}
    )

    items
  end

  @doc "Whether every item of `items` is done."
  @spec done?([t()]) :: boolean()
  def done?(items), do: Enum.all?(items, & &1.done)

  defp built(%{__struct__: __MODULE__} = item), do: [item]

  defp built(%{} = item) do
    case builder(item) do
      {:ok, built} ->
        [built]

      {:error, _errors} ->
        Logger.warning("dropped a malformed to-do item of a workflow: #{Raised.entry(item)}")
        []
    end
  end

  defp built(item) do
    Logger.warning("dropped a malformed to-do item of a workflow: #{Raised.entry(item)}")
    []
  end

  defp own(workflow) do
    draft = Readable.of(workflow)
    steps = Draft.get(draft, ["steps"]) || []

    [
      %{
        key: "steps",
        label: gettext_noop("Add at least one step"),
        done: steps != [],
        action: "builder"
      },
      %{
        key: "set_up",
        label: gettext_noop("Its steps are set up"),
        done: steps != [] and not Enum.any?(workflow.draft_problems || [], &problem?/1),
        action: "builder"
      },
      %{
        key: "answers",
        label: gettext_noop("Someone answers its cards"),
        done: answered?(draft, steps)
      },
      %{
        key: "sandbox",
        label: sandbox_label(),
        done: workflow.tried_in_sandbox == true,
        action: "try"
      }
    ]
    |> Enum.reject(&(&1.key == "sandbox" and not sandbox_first?(draft)))
  end

  @doc "What the to-do item of the first try in the sandbox says, untranslated."
  @spec sandbox_label() :: String.t()
  def sandbox_label, do: gettext_noop("Try it once in the sandbox")

  @doc """
  Whether `draft` asks for a try in the sandbox before it is published: yes unless "Try it in the
  sandbox first" was turned off when it was made (`metadata.sandbox_first` `false`).
  """
  @spec sandbox_first?(map() | nil) :: boolean()
  def sandbox_first?(draft), do: Draft.get(draft || %{}, ["metadata", "sandbox_first"]) != false

  defp problem?(%{"warning" => true}), do: false
  defp problem?(_problem), do: true

  defp answered?(draft, _steps), do: unanswered(draft) == []

  @doc """
  The steps of `draft` that ask a person and name no one to answer, in the draft's order, or `[]`
  when the draft names who answers every card (`metadata.cards.answered_by`). The `answers` item
  is open while this is not empty; the builder pins it on each of these steps.
  """
  @spec unanswered(map()) :: [map()]
  def unanswered(draft) do
    case Draft.get(draft, ["metadata", "cards", "answered_by"]) do
      named when named not in [nil, []] ->
        []

      _none ->
        draft
        |> Draft.get(["steps"])
        |> List.wrap()
        |> Enum.filter(&(asks?(&1) and get_in(&1, ["settings", "answered_by"]) in [nil, []]))
    end
  end

  defp asks?(%{"type" => type}) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  defp asks?(_step), do: false
end
