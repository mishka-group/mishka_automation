# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.TriggerForm do
  @moduledoc """
  The "Add a trigger" and "Edit the trigger" form of One workflow's Triggers tab (#56): one gervaz
  form over a resource with no table. "What starts it?" offers every installed trigger type
  (`MishkaAutomation.Plugins.infos(:trigger_types)`; the manual one is always there, so it is not
  offered), and each type shows only its own fields. Saving adds the trigger
  (`MishkaAutomation.Trigger :add`) or changes the one named in `trigger_id` (`:edit`) as the
  person; a refused value is drawn under its own field.

  The form is opened with `workflow_id`, `trigger_id` (for an edit) and the values to start from
  in its `defaults` (`defaults/2`). The saved record carries the trigger's `title` and, for a new
  webhook, its `secret`, which the tab shows once.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Meanwhile, SiteClock}
  alias MishkaAutomation.Triggers.{Events, HowOften, TriggerForm}
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @event_settings MishkaAutomation.Workflow.Trigger.Event

  mishka_gervaz do
    form do
      identity do
        name :trigger_form
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :kind do
          fields [:opened, :workflow_id, :trigger_id, :kind]
        end

        group :settings do
          fields [
            :how_often,
            :weekday,
            :at,
            :timezone,
            :cron,
            :missed,
            :event,
            :only_when,
            :own_changes,
            :timeout_ms,
            :fallback,
            :refusal,
            :verify,
            :respond,
            :signal,
            :channel,
            :starts_with,
            :gather,
            :gather_most,
            :gather_seconds
          ]

          ui do
            columns 2
          end
        end

        group :repeat do
          fields [:dedupe]
        end
      end

      fields do
        field :opened, :hidden

        field :workflow_id, :hidden
        field :trigger_id, :hidden

        field :kind, :choice_cards do
          default "schedule"
          options &TriggerForm.kind_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "What starts it?") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "By hand is always on: anyone who may run it can press Run now. Add a trigger for what else starts it."
              )
            end
          end
        end

        field :how_often, :select do
          default "day"
          options &WorkflowParts.how_often_options/0
          visible &TriggerForm.schedule?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "How often") end
          end
        end

        field :weekday, :select do
          default "1"
          options &HowOften.weekdays/0
          visible &TriggerForm.often?(&1, ["week"])

          ui do
            label fn -> dgettext("mishka_gervaz", "On") end
          end
        end

        field :at, :select do
          default "02:00"
          mode :search
          options &HowOften.times(&1.defaults[:at])
          visible &TriggerForm.often?(&1, ["day", "week"])

          ui do
            label fn -> dgettext("mishka_gervaz", "At") end
          end
        end

        field :timezone, :select do
          mode :search
          options &SiteClock.options(FormState.site_id(&1))
          visible &TriggerForm.schedule?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Time zone") end
          end
        end

        field :cron, :text do
          default "0 2 * * *"

          visible fn state ->
            TriggerForm.schedule?(state) and
              FormState.value(state, :how_often, "day") == "cron"
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Cron line") end
            placeholder "0 9 * * 1"
          end
        end

        field :missed, :select do
          options &TriggerForm.missed_options/0
          visible &TriggerForm.schedule?/1

          ui do
            span 2

            label fn ->
              dgettext("mishka_gervaz", "When a time was missed (the server was down)")
            end
          end
        end

        field :event, :select do
          mode :search
          page_size 20
          options &Pickers.events/1
          visible fn state -> FormState.value(state, :kind, "schedule") == "event" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which event") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the events by name or key") end
            empty_text fn -> dgettext("mishka_gervaz", "No event matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every event the CMS and this site's extensions fire. The fields it hands show below once one is picked."
              )
            end
          end
        end

        field :only_when, :text do
          max_length 200
          visible fn state -> FormState.value(state, :kind, "schedule") == "event" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Only when") end
            placeholder ~s(language is "en")

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A condition on the data of the event, with is, is not or contains, several joined with and. Empty means always."
              )
            end
          end
        end

        field :own_changes, :select do
          default "skip"
          options &MishkaAutomation.Workflow.Trigger.Event.own_changes_options/0

          visible fn state ->
            FormState.value(state, :kind, "schedule") == "event" and
              not TriggerForm.answers?(state)
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A change its own run makes") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "When a step of this workflow changes what it listens on. Starting it again repeats until the site's limit of workflows in a row stops it."
              )
            end
          end
        end

        field :timeout_ms, :number do
          min 50
          visible &TriggerForm.answers?/1

          ui do
            label &MishkaAutomation.Workflow.Trigger.wait_label/0

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The person's action waits this long for the answer, never longer."
              )
            end
          end
        end

        field :fallback, :select do
          default "pass"
          options &TriggerForm.fallback_options/1
          visible &TriggerForm.answers?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When no answer came in time") end
          end
        end

        field :refusal, :text do
          max_length 200
          visible &TriggerForm.refuses?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What the person reads") end

            placeholder fn ->
              dgettext("mishka_gervaz", "This could not be checked. Try again soon.")
            end
          end
        end

        field :verify, :select do
          default "hmac_sha256"
          options &TriggerForm.verify_options/1
          visible fn state -> FormState.value(state, :kind, "schedule") == "webhook" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How we know the call is real") end
          end
        end

        field :respond, :select do
          default "started"
          options &TriggerForm.respond_options/1
          visible fn state -> FormState.value(state, :kind, "schedule") == "webhook" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What the caller is answered") end
          end
        end

        field :signal, :text do
          max_length 120
          visible fn state -> FormState.value(state, :kind, "schedule") == "signal" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Signal") end
            placeholder "issue.labeled"
          end
        end

        field :channel, :select do
          mode :search
          page_size 20
          options &Pickers.chat_places/1
          visible fn state -> FormState.value(state, :kind, "schedule") == "chat" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Where it listens") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Search the rooms of this site's chats")
            end

            empty_text fn ->
              dgettext("mishka_gervaz", "No room of a chat: connect an account on Bots first")
            end
          end
        end

        field :starts_with, :text do
          max_length 120
          visible fn state -> FormState.value(state, :kind, "schedule") == "chat" end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Only when it starts with") end
            placeholder "/order"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Empty: every message that is meant for the bot. A run a chat starts asks a person before each step that changes something."
              )
            end
          end
        end

        field :gather, :toggle do
          default false

          visible fn state ->
            FormState.value(state, :kind, "schedule") in ["event", "webhook"] and
              not TriggerForm.answers?(state)
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Gather events") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "One run for many events, not one for each: the run holds them as a list, input.items, which a For each group goes through. For an import that changes thousands of things at once."
              )
            end
          end
        end

        field :gather_most, :number do
          default 1000
          min 2
          max 10_000
          visible &TriggerForm.gathers?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "At most") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Events in one run. Never more than the For each goes through."
              )
            end
          end
        end

        field :gather_seconds, :number do
          default 10
          min 1
          max 300
          visible &TriggerForm.gathers?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or after") end

            description fn ->
              dgettext("mishka_gervaz", "Seconds the first event waits for others.")
            end
          end
        end

        field :dedupe, :toggle do
          default true
          visible fn state -> not TriggerForm.answers?(state) end

          ui do
            label fn -> dgettext("mishka_gervaz", "The same event twice starts one run") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Events carry an id. A repeat within 24 hours is dropped."
              )
            end
          end
        end
      end

      layout do
        notice :next_starts do
          position {:after_group, :settings}
          type :neutral
          content &HowOften.note(HowOften.chosen(&1, "day"), FormState.site_id(&1))
          show_when &TriggerForm.schedule?/1
        end

        notice :answers do
          position {:after_group, :settings}
          type :info
          content &TriggerForm.answers_note/1
          show_when &TriggerForm.answers?/1
        end

        notice :event_fields do
          position {:after_group, :settings}
          type :neutral
          content &TriggerForm.event_fields/1
          show_when &TriggerForm.event_fields?/1
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save the trigger") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :opened,
        :workflow_id,
        :trigger_id,
        :kind,
        :how_often,
        :weekday,
        :at,
        :timezone,
        :cron,
        :missed,
        :event,
        :only_when,
        :own_changes,
        :timeout_ms,
        :fallback,
        :refusal,
        :verify,
        :respond,
        :signal,
        :channel,
        :starts_with,
        :gather,
        :gather_most,
        :gather_seconds,
        :dedupe
      ]

      manual TriggerForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :workflow_id, :string, public?: true
    attribute :trigger_id, :string, public?: true
    attribute :kind, :string, public?: true
    attribute :how_often, :string, public?: true
    attribute :weekday, :string, public?: true
    attribute :at, :string, public?: true
    attribute :timezone, :string, public?: true
    attribute :cron, :string, public?: true
    attribute :missed, :string, public?: true
    attribute :event, :string, public?: true
    attribute :only_when, :string, public?: true
    attribute :own_changes, :string, public?: true
    attribute :timeout_ms, :integer, public?: true
    attribute :fallback, :string, public?: true
    attribute :refusal, :string, public?: true
    attribute :verify, :string, public?: true
    attribute :respond, :string, public?: true
    attribute :signal, :string, public?: true
    attribute :channel, :string, public?: true
    attribute :starts_with, :string, public?: true
    attribute :gather, :boolean, public?: true
    attribute :gather_most, :integer, public?: true
    attribute :gather_seconds, :integer, public?: true
    attribute :dedupe, :boolean, public?: true
    attribute :title, :string, public?: true
    attribute :secret, :string, public?: true, sensitive?: true
    attribute :added?, :boolean, public?: true, default: false
  end

  @doc "Whether the form shows a schedule's fields."
  @spec schedule?(map()) :: boolean()
  def schedule?(state), do: FormState.value(state, :kind, "schedule") == "schedule"

  @doc "Whether the form of `state` is a schedule that starts as often as one of `often`."
  @spec often?(map(), [String.t()]) :: boolean()
  def often?(state, often),
    do: schedule?(state) and FormState.value(state, :how_often, "day") in often

  @doc "Whether the form shows the limits of a trigger that gathers its events."
  @spec gathers?(map()) :: boolean()
  def gathers?(%{defaults: %{settings_module: @event_settings}} = state),
    do: setup_value(state, "gather") == true

  def gathers?(state),
    do:
      FormState.value(state, :kind, "schedule") in ["event", "webhook"] and
        FormState.value(state, :gather, false) in [true, "true", "on"]

  @doc """
  Whether the picked event waits for an answer (`MishkaAutomation.Triggers.Events.answering?/1`), so the
  form asks how long and what happens without one, and nothing a background start has. In the
  builder Inspector's Setup too.
  """
  @spec answers?(map()) :: boolean()
  def answers?(%{defaults: %{settings_module: @event_settings}} = state),
    do: state |> picked_event() |> Events.answering?()

  def answers?(state),
    do:
      FormState.value(state, :kind, "schedule") == "event" and
        state |> picked_event() |> Events.answering?()

  @doc "Whether an answering start refuses when no answer came, so the sentence for it is asked."
  @spec refuses?(map()) :: boolean()
  def refuses?(state),
    do: answers?(state) and FormState.value(state, :fallback, "pass") == "refuse"

  @doc "What may happen when no answer came (`MishkaAutomation.Workflow.Trigger.Event.fallback_options/1`)."
  @spec fallback_options(map()) :: [{String.t(), String.t()}]
  def fallback_options(state),
    do: state |> picked_event() |> Events.answer() |> @event_settings.fallback_options()

  @doc """
  The sentences under an event that waits for an answer: what the workflow must say, and, for a
  workflow that is not a memory one, why it cannot and where to switch it.
  """
  @spec answers_note(map()) :: String.t()
  def answers_note(state) do
    said =
      case state |> picked_event() |> Events.answer() do
        :changeset ->
          dgettext(
            "mishka_gervaz",
            "This start checks something while it is being done. The action waits for this workflow, so it answers at once and cannot ask a person. Its step Answer the caller says allow: yes or no, and for a no the reason the person reads on the form."
          )

        _value ->
          dgettext(
            "mishka_gervaz",
            "The action waits for this workflow, so it answers at once and cannot ask a person. It goes on with the value its step Answer the caller hands out."
          )
      end

    masters = if state |> picked_event() |> Events.master_unasked?(), do: master_note()
    durable = if state.defaults[:run_mode] == :durable, do: durable_note()

    [said, masters, durable] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
  end

  defp master_note,
    do:
      dgettext(
        "mishka_gervaz",
        "Only a site admin's own is asked about: this CMS version does not ask when a master does the same."
      )

  defp durable_note,
    do:
      dgettext(
        "mishka_gervaz",
        "This workflow is durable (it writes every step down and can wait for days), so it cannot: its runs begin only after the action is done. Switch it to memory (it runs at once and writes nothing down) on its Settings tab, publish it, then add this trigger."
      )

  @doc "Every installed trigger type but the manual one, as cards."
  @spec kind_options() :: [keyword()]
  def kind_options do
    for info <- MishkaAutomation.Plugins.infos(:trigger_types),
        info.key != "manual" do
      [label: info.label, value: info.key, description: info.summary]
    end
  end

  @doc "What to do about a time the server missed."
  @spec missed_options() :: [{String.t(), String.t()}]
  def missed_options do
    [
      {dgettext("mishka_gervaz", "Run once, as soon as it is back"), "once"},
      {dgettext("mishka_gervaz", "Skip it"), "skip"},
      {dgettext("mishka_gervaz", "Run every missed time"), "each"}
    ]
  end

  @doc "What a webhook's call is answered (`MishkaAutomation.Workflow.Trigger.Webhook.respond_options/0`)."
  @spec respond_options(map()) :: [{String.t(), String.t()}]
  def respond_options(_state), do: MishkaAutomation.Workflow.Trigger.Webhook.respond_options()

  @doc """
  How a webhook's call is checked (`MishkaAutomation.Workflow.Trigger.Webhook.verify_options/1`);
  "Nothing" only while the site allows an unsigned one.
  """
  @spec verify_options(map()) :: [{String.t(), String.t()}]
  def verify_options(state) do
    state
    |> Map.get(:defaults, %{})
    |> Map.get(:signed, true)
    |> MishkaAutomation.Workflow.Trigger.Webhook.verify_options()
  end

  @doc """
  Whether the form's trigger is a CMS event whose fields are known, which `event_fields/1` names.
  `kind` is the form's field holding the trigger's type: `:kind` here, `:trigger_type` in the New
  workflow form (`MishkaAutomation.Resources.Fragments.WorkflowAdmin`). The builder Inspector's
  Setup of an event trigger (`MishkaAutomation.Builder.StepSetup`, opened with the event's
  `settings_module`) holds the event in its settings and has no type field.
  """
  @spec event_fields?(map(), atom()) :: boolean()
  def event_fields?(state, kind \\ :kind)

  def event_fields?(%{defaults: %{settings_module: @event_settings}} = state, _kind),
    do: picked_fields(state) != []

  def event_fields?(state, kind),
    do: FormState.value(state, kind, nil) == "event" and picked_fields(state) != []

  @doc """
  The sentence under the event's settings naming the fields the picked event hands a run, which
  "Only when" and the steps read (`MishkaAutomation.Triggers.Events.field_paths/1`), in the
  Triggers tab's window, the New workflow form and the builder Inspector alike.
  """
  @spec event_fields(map()) :: String.t()
  def event_fields(state) do
    fields = Enum.join(picked_fields(state), ", ")

    case gathers?(state) do
      true ->
        dgettext(
          "mishka_gervaz",
          "Each event of the list holds: {$fields}. A step of the For each reads them under item.",
          fields: fields
        )

      false ->
        dgettext(
          "mishka_gervaz",
          "This event hands the run: {$fields}. A step reads them under input.",
          fields: fields
        )
    end
  end

  defp picked_fields(state) do
    case picked_event(state) do
      "" -> []
      event -> Events.field_paths(event)
    end
  end

  defp picked_event(%{defaults: %{settings_module: @event_settings}} = state),
    do: setup_value(state, "event") || ""

  defp picked_event(state), do: FormState.value(state, :event, "")

  # A setting of the builder Inspector's Setup, nil for an empty one.
  defp setup_value(state, name), do: state |> FormState.settings() |> Map.get(name) |> filled()

  defp filled(""), do: nil
  defp filled(value), do: value

  @doc """
  What the form starts from: a new trigger with the site's defaults, or `trigger`'s own values.
  """
  @spec defaults(String.t(), MishkaAutomation.Trigger.t() | nil, String.t() | nil) :: map()
  def defaults(workflow_id, trigger, site_id) do
    site = MishkaAutomation.Triggers.Defaults.all(site_id)
    gathered = MishkaAutomation.Triggers.Gather.plan(%{})

    base = %{
      workflow_id: workflow_id,
      site_id: site_id,
      kind: "schedule",
      how_often: "day",
      weekday: "1",
      at: "02:00",
      timezone: site["timezone"],
      missed: site["missed"],
      cron: "0 2 * * *",
      verify: "hmac_sha256",
      respond: "started",
      gather: false,
      gather_most: gathered.most,
      gather_seconds: gathered.seconds,
      dedupe: true,
      signed: site["signed"]
    }

    Map.merge(base, values(trigger))
  end

  @doc "What `trigger` has of what the form saves, as one value (`MishkaAutomation.Meanwhile`)."
  @spec kept(MishkaAutomation.Trigger.t()) :: map()
  def kept(trigger), do: %{trigger: Map.take(trigger, [:type, :settings, :dedupe])}

  defp values(nil), do: %{}

  defp values(%{settings: settings} = trigger) do
    asked = HowOften.asked(settings)

    %{
      trigger_id: trigger.id,
      opened: trigger |> kept() |> Meanwhile.opened(),
      kind: trigger.type,
      dedupe: trigger.dedupe,
      how_often: asked["how_often"],
      weekday: asked["weekday"],
      at: asked["at"],
      cron: settings["cron"],
      timezone: settings["cron"] && (settings["timezone"] || SiteClock.same()),
      missed: settings["missed"],
      event: settings["event"],
      only_when: settings["only_when"],
      own_changes: settings["own_changes"],
      timeout_ms: settings["timeout_ms"],
      fallback: settings["fallback"],
      refusal: settings["refusal"],
      verify: settings["verify"],
      respond: settings["respond"],
      signal: settings["name"],
      channel: settings["channel"],
      starts_with: settings["starts_with"],
      gather: settings["gather"],
      gather_most: settings["gather_most"],
      gather_seconds: settings["gather_seconds"]
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end
end

defmodule MishkaAutomation.Triggers.TriggerForm.Save do
  @moduledoc """
  Saves the trigger form (`MishkaAutomation.Triggers.TriggerForm`): its answers become the type and
  settings of a `MishkaAutomation.Trigger`, added or changed as the person (`:add`, `:edit`), or
  for a master on the workflow's site (`:master_add`, `:master_edit`).
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Scope
  alias MishkaAutomation.Triggers.{HowOften, TriggerForm}

  @fields %{name: :signal, type: :kind, settings: :kind}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = changeset.attributes
    kind = typed[:kind] || "schedule"

    attributes = %{type: kind, settings: settings(kind, typed), dedupe: typed[:dedupe] != false}

    with {:ok, workflow} <- workflow(typed[:workflow_id], actor),
         {:ok, trigger} <- save(typed[:trigger_id], workflow, attributes, typed[:opened], actor) do
      {:ok,
       struct(changeset.resource, %{
         id: trigger.id,
         workflow_id: workflow.id,
         trigger_id: trigger.id,
         kind: trigger.type,
         title: trigger.title,
         secret: trigger.__metadata__[:secret],
         added?: is_nil(typed[:trigger_id])
       })}
    else
      {:error, %Ash.Error.Invalid{errors: errors}} -> {:error, Enum.map(errors, &on_field/1)}
      {:error, error} -> {:error, error}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp workflow(id, actor) when is_binary(id) do
    MishkaAutomation.Workflow
    |> Ash.get(id, action: :read_any, actor: actor)
  end

  defp workflow(_id, _actor), do: {:error, Ash.Error.Forbidden.exception([])}

  defp save(nil, workflow, attributes, _opened, actor) do
    Scope.create(
      MishkaAutomation.Trigger,
      :add,
      Map.put(attributes, :workflow_id, workflow.id),
      actor,
      workflow.site_id
    )
  end

  # Its kind and its settings mean something only together, so a trigger is one value.
  defp save(id, workflow, attributes, opened, actor) do
    with {:ok, trigger} <-
           Ash.get(MishkaAutomation.Trigger, id, actor: actor, tenant: workflow.site_id),
         {:ok, %{trigger: mine}} <-
           Meanwhile.mine(opened, %{trigger: attributes}, TriggerForm.kept(trigger)) do
      Scope.update(trigger, :edit, mine, actor)
    end
  end

  defp settings("schedule", typed) do
    %{
      "cron" => HowOften.cron(typed),
      "timezone" => typed[:timezone],
      "missed" => typed[:missed]
    }
  end

  defp settings("event", typed) do
    %{
      "event" => typed[:event],
      "only_when" => typed[:only_when],
      "own_changes" => own_changes(typed[:own_changes]),
      "timeout_ms" => typed[:timeout_ms],
      "fallback" => typed[:fallback],
      "refusal" => typed[:refusal]
    }
    |> Map.merge(gather(typed))
  end

  defp settings("webhook", typed) do
    Map.merge(
      %{"verify" => typed[:verify], "respond" => typed[:respond] || "started"},
      gather(typed)
    )
  end

  defp settings("signal", typed), do: %{"name" => typed[:signal]}

  defp settings("chat", typed),
    do: %{"channel" => typed[:channel], "starts_with" => typed[:starts_with]}

  defp settings(_kind, _typed), do: %{}

  # Kept only while it gathers, so any other trigger's settings read as before.
  defp gather(%{gather: true} = typed),
    do: %{
      "gather" => true,
      "gather_most" => typed[:gather_most],
      "gather_seconds" => typed[:gather_seconds]
    }

  defp gather(_typed), do: %{}

  # "skip" is the default, so it is not stored: a trigger saved before the choice reads the same.
  defp own_changes("start"), do: "start"
  defp own_changes(_skip), do: nil

  defp on_field(%{field: field} = error) when is_atom(field) and not is_nil(field),
    do: %{error | field: Map.get(@fields, field, field), path: []}

  defp on_field(error), do: error

  @doc false
  def fields, do: @fields
end
