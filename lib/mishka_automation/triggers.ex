# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers do
  @moduledoc """
  How a trigger (`MishkaAutomation.Trigger`) starts a run, the one place every kind of trigger goes
  through (#15): a schedule's tick, a webhook call, a CMS event, a named signal, another
  extension's trigger type.

  `fire/2` checks, in order, and stores the incoming event as one `MishkaAutomation.Signal` with
  what happened:

    1. the trigger is on and not removed, else `skipped`;
    2. Automation is on for the site (`MishkaAutomation.Settings.Switch`), else `skipped`;
    3. the workflow is live (active), else `skipped`;
    4. the same event id did not start a run within the site's hours (`dedupe_hours`, when the
       trigger keeps `dedupe`), else `repeated`;
    5. the workflow was not started more than the site's `per_minute` times by its triggers in
       the last minute, else `skipped`;
    6. the workflow has no run going, else `already_running`; the checks, the start and the
       signal hold a Postgres advisory lock on the workflow for their transaction, so two events
       of one workflow arriving at the same instant start one run;
    7. someone to run as: the workflow's owner, else the person who added the trigger, else
       `failed`.

  Then it starts the run with `MishkaAutomation.start_run` only, as that person, with what the
  trigger's type says started it (`started_by/0`) and the trigger's title; the run's own checks
  (`MishkaAutomation.Engine.BeforeStart`: the site switch, plugins such as a budget) and the
  workflow's input shape still hold, and their sentence is the signal's note (`failed`).

  A run starts as the workflow's owner because a trigger never acts with more than a person of the
  project may: the owner's roles and permissions hold for every step, as for a run started by
  hand.

  ## Telemetry

    * `[:mishka_cms, :automation_trigger, :fired]` after every signal, with the metadata
      `:site_id`, `:trigger_id`, `:workflow_id`, `:source` and `:outcome`.
    * `[:mishka_cms, :automation_trigger, :unmatched]` when a CMS event or a named signal reached
      no trigger (none listens, or none's "Only when" held), with the measurement `:listening`
      (how many listen on it) and the metadata `:site_id`, `:kind` (`"event"` or `"signal"`),
      `:name` and `:event_id`; a `Logger.debug` line says the same. It stores no signal: every
      CMS write would otherwise fill the site's log.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.{Plugins, Run, Signal, Trigger}
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Triggers.{Defaults, Events, OnlyWhen}

  @engine %{private: %{ash_oban?: true}}
  @fired [:mishka_cms, :automation_trigger, :fired]
  @unmatched [:mishka_cms, :automation_trigger, :unmatched]
  @going [:queued, :running, :waiting]
  # The first key of the advisory lock a trigger's start holds per workflow (`fire/2`), so it
  # never meets another lock of the database.
  @lock_space 0x4D41_7472

  @typedoc "What arrived: where from, its id, its data, and whether it is a test."
  @type given :: %{
          optional(:source) => String.t(),
          optional(:event_id) => String.t() | nil,
          optional(:payload) => map(),
          optional(:sandbox) => boolean(),
          optional(:actor) => map() | nil
        }

  @doc "Attach to it to hear every signal stored, with its outcome (see the moduledoc)."
  @spec fired_event() :: [atom()]
  def fired_event, do: @fired

  @doc "Attach to it to hear a CMS event or a named signal that no trigger took (see the moduledoc)."
  @spec unmatched_event() :: [atom()]
  def unmatched_event, do: @unmatched

  @doc "The private context the engine writes triggers and signals in."
  @spec engine() :: map()
  def engine, do: @engine

  @doc "The trigger type of `key`, a core one or an extension's."
  @spec type(String.t()) :: {:ok, module()} | :error
  def type(key), do: Plugins.fetch(:trigger_types, key)

  @doc """
  Fires `trigger` with what arrived (`given`), as described in the moduledoc, and answers the
  stored signal.
  """
  @spec fire(Trigger.t(), given()) :: {:ok, Signal.t()} | {:error, term()}
  def fire(%Trigger{} = trigger, given) do
    {:ok, module} = type_or_manual(trigger.type)
    workflow = workflow(trigger)
    source = given[:source] || module.info().source

    locked(workflow, fn ->
      result =
        with :ok <- live(trigger, workflow),
             :ok <- not_repeated(trigger, given[:event_id]),
             :ok <- not_too_often(workflow),
             :ok <- not_running(workflow),
             {:ok, actor} <- runs_as(workflow, trigger) do
          start(workflow, trigger, module, actor, given)
        end

      {outcome, note, run} = said(result)

      store(trigger, workflow, source, outcome, note, run, given)
    end)
  end

  # The checks, the start and the signal run in one Ash transaction (its notifications are sent
  # once it commits) holding a Postgres advisory lock on the workflow, released at its end: a
  # second event of the same workflow waits there, then sees the first one's run
  # (`already_running`) or its signal (`repeated`).
  defp locked(workflow, fun) do
    repo = AshPostgres.DataLayer.Info.repo(Run, :mutate)

    [Run, Signal]
    |> Ash.transact(fn ->
      repo.query!("SELECT pg_advisory_xact_lock($1, $2)", [@lock_space, lock_key(workflow.id)])
      fun.()
    end)
    |> case do
      {:ok, stored} -> stored
      {:error, _error} = error -> error
    end
  end

  defp lock_key(workflow_id), do: :erlang.phash2(workflow_id, 2_147_483_647)

  defp type_or_manual(key) do
    case type(key) do
      {:ok, module} -> {:ok, module}
      :error -> {:ok, MishkaAutomation.TriggerType.Manual}
    end
  end

  defp workflow(trigger) do
    MishkaAutomation.Workflow
    |> Ash.get!(trigger.workflow_id,
      tenant: trigger.site_id,
      authorize?: false,
      load: [:owner]
    )
  end

  defp live(%{on: false}, _workflow), do: {:skipped, gettext("The trigger is off.")}

  defp live(%{removed_at: at}, _workflow) when not is_nil(at),
    do: {:skipped, gettext("The trigger was removed.")}

  defp live(trigger, workflow) do
    cond do
      not Switch.on?(trigger.site_id) ->
        {:skipped, gettext("Automation is switched off on this site.")}

      workflow.state != :active ->
        {:skipped, gettext("The workflow is not live, so it starts nothing.")}

      true ->
        :ok
    end
  end

  defp not_repeated(%{dedupe: false}, _event_id), do: :ok
  defp not_repeated(_trigger, nil), do: :ok

  defp not_repeated(trigger, event_id) do
    since =
      DateTime.add(DateTime.utc_now(), -Defaults.get("dedupe_hours", trigger.site_id), :hour)

    Signal
    |> Ash.Query.filter(
      trigger_id == ^trigger.id and event_id == ^event_id and outcome == :started and
        inserted_at >= ^since
    )
    |> Ash.exists?(tenant: trigger.site_id, authorize?: false)
    |> case do
      true -> {:repeated, gettext("The same event arrived before, so it started nothing.")}
      false -> :ok
    end
  end

  defp not_too_often(workflow) do
    limit = Defaults.get("per_minute", workflow.site_id)
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    count =
      Run
      |> Ash.Query.filter(
        workflow_id == ^workflow.id and started_by_kind != :person and inserted_at >= ^since
      )
      |> Ash.count!(tenant: workflow.site_id, authorize?: false)

    case count >= limit do
      true ->
        {:skipped, gettext("Over %{count} starts a minute; it waits for the next.", count: limit)}

      false ->
        :ok
    end
  end

  defp not_running(workflow) do
    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id and state in ^@going)
    |> Ash.exists?(tenant: workflow.site_id, authorize?: false)
    |> case do
      true -> {:already_running, gettext("Skipped: this workflow is already running.")}
      false -> :ok
    end
  end

  defp runs_as(%{owner_id: id}, _trigger) when is_binary(id), do: person(id)
  defp runs_as(_workflow, %{created_by_id: id}) when is_binary(id), do: person(id)

  defp runs_as(_workflow, _trigger),
    do: {:failed, gettext("This workflow has no owner to run as.")}

  defp person(id) do
    case MishkaAutomation.Engine.Actor.lookup(%{"id" => id}) do
      {:ok, %{} = user} -> {:ok, user}
      _gone -> {:failed, gettext("The person it runs as is gone.")}
    end
  end

  defp start(workflow, trigger, module, actor, given) do
    payload = given[:payload] || %{}

    %{workflow_id: workflow.id, input: payload, sandbox: given[:sandbox] == true}
    |> MishkaAutomation.start_run(
      actor: given[:actor] || actor,
      tenant: workflow.site_id,
      context: %{
        automation_trigger: %{started_by: started_by(module, given), label: trigger.title}
      }
    )
    |> case do
      {:ok, run} -> {:started, nil, run}
      {:error, error} -> {:failed, sentence(error)}
    end
  end

  defp started_by(_module, %{sandbox: true}), do: :person
  defp started_by(module, _given), do: module.info().started_by

  defp sentence(%{errors: [_ | _] = errors}), do: Enum.map_join(errors, " ", &Exception.message/1)
  defp sentence(error) when is_exception(error), do: Exception.message(error)
  defp sentence(_error), do: gettext("The run could not start.")

  defp said({:started, nil, run}), do: {:started, nil, run}
  defp said({outcome, note}), do: {outcome, note, nil}

  defp store(trigger, workflow, source, outcome, note, run, given) do
    attributes = %{
      source: source,
      kind: trigger.type,
      event_id: given[:event_id],
      outcome: outcome,
      note: note && String.slice(note, 0, 500),
      payload: cut(given[:payload] || %{}),
      sandbox: given[:sandbox] == true,
      trigger_id: trigger.id,
      workflow_id: workflow.id,
      run_id: run && run.id
    }

    result =
      Signal
      |> Ash.Changeset.for_create(:store, attributes, tenant: trigger.site_id, context: @engine)
      |> Ash.create()

    :telemetry.execute(@fired, %{}, %{
      site_id: trigger.site_id,
      trigger_id: trigger.id,
      workflow_id: workflow.id,
      source: source,
      outcome: outcome
    })

    result
  end

  @doc """
  Stores an incoming event that no trigger took: a webhook call refused for its signature, before
  any run. `attributes` holds `:source`, `:kind`, `:event_id`, `:outcome`, `:note`, `:payload`,
  and the `:trigger_id` and `:workflow_id` it was meant for.
  """
  @spec refused(String.t(), map()) :: {:ok, Signal.t()} | {:error, term()}
  def refused(site_id, attributes) do
    attributes = Map.update(attributes, :payload, %{}, &cut/1)

    result =
      Signal
      |> Ash.Changeset.for_create(:store, attributes, tenant: site_id, context: @engine)
      |> Ash.create()

    :telemetry.execute(@fired, %{}, %{
      site_id: site_id,
      trigger_id: attributes[:trigger_id],
      workflow_id: attributes[:workflow_id],
      source: attributes[:source],
      outcome: attributes[:outcome]
    })

    result
  end

  @doc """
  What arrived, as a signal keeps it: every value under a name that reads like a secret hidden
  (`MishkaAutomation.Engine.Lines.received/1`), text cut to 300 characters, at most 40 names a
  level and four levels deep.
  """
  @spec cut(term()) :: map()
  def cut(payload) when is_map(payload), do: payload |> Lines.received() |> shortened(0)
  def cut(_payload), do: %{}

  defp shortened(map, depth) when is_map(map) and depth < 4,
    do:
      map
      |> Enum.take(40)
      |> Map.new(fn {key, value} -> {to_string(key), shortened(value, depth + 1)} end)

  defp shortened(list, depth) when is_list(list) and depth < 4,
    do: list |> Enum.take(40) |> Enum.map(&shortened(&1, depth + 1))

  defp shortened(text, _depth) when is_binary(text) and byte_size(text) > 300,
    do: String.slice(text, 0, 300) <> "…"

  defp shortened(value, _depth) when is_map(value) or is_list(value), do: "…"
  defp shortened(value, _depth), do: value

  @doc """
  Sends a test of `trigger` as `actor`: a sandbox run of its workflow (a draft's included), as that
  person, stored as a `test` signal. A test never moves the trigger's last time.
  """
  @spec test(Trigger.t(), map()) :: {:ok, Signal.t()} | {:error, term()}
  def test(%Trigger{} = trigger, actor) do
    {:ok, module} = type_or_manual(trigger.type)
    workflow = workflow(trigger)

    given = %{
      source: "test",
      sandbox: true,
      actor: actor,
      event_id: nil,
      payload: %{"test" => true}
    }

    result =
      case Switch.on?(trigger.site_id) do
        true -> start(workflow, trigger, module, actor, given)
        false -> {:skipped, gettext("Automation is switched off on this site.")}
      end

    {outcome, note, run} = said(result)

    store(trigger, workflow, "test", outcome, note, run, given)
  end

  @doc """
  A CMS event (a key of `MishkaAutomation.Triggers.Events`) happened to `record`: every trigger of
  the record's site that listens on it, and whose "Only when" holds, gets a `:hear` job with the
  event's id and the record's public fields. The cost when no trigger listens is one indexed read.
  Answers how many triggers were queued.
  """
  @spec heard(String.t(), struct() | map(), map() | nil) :: non_neg_integer()
  def heard(key, record, meta) do
    site_id = (is_map(meta) && meta[:site_id]) || Map.get(record, :site_id)
    heard_on(site_id, "event", key, record_id(key, record), fields(record))
  end

  defp heard_on(nil, _type, _name, _event_id, _payload), do: 0

  defp heard_on(site_id, type, name, event_id, payload) do
    listening =
      Trigger
      |> Ash.Query.for_read(:listening, %{type: type, name: name})
      |> Ash.read!(tenant: site_id, context: @engine)

    listening
    |> Enum.filter(&OnlyWhen.holds?(&1.settings["only_when"], payload))
    |> Enum.map(fn trigger ->
      AshOban.run_trigger(trigger, :hear,
        action_arguments: %{event_id: event_id, payload: payload}
      )
    end)
    |> length()
    |> unmatched(length(listening), %{
      site_id: site_id,
      kind: type,
      name: name,
      event_id: event_id
    })
  end

  defp unmatched(0, listening, meta) do
    :telemetry.execute(@unmatched, %{listening: listening}, meta)

    Logger.debug(fn ->
      "automation: #{meta.kind} #{meta.name} on site #{meta.site_id} matched no trigger " <>
        "(#{listening} listening, none whose condition held)"
    end)

    0
  end

  defp unmatched(queued, _listening, _meta), do: queued

  defp record_id(key, %{id: id} = record) do
    at = Map.get(record, :updated_at) || Map.get(record, :inserted_at)
    "#{key}:#{id}:#{at && DateTime.to_unix(at, :microsecond)}"
  end

  defp record_id(_key, _record), do: nil

  @doc "The public fields of an event's record, as plain data a run takes as its input."
  @spec fields(struct() | map()) :: map()
  def fields(%resource{} = record) do
    case Ash.Resource.Info.resource?(resource) do
      true ->
        resource
        |> Ash.Resource.Info.public_attributes()
        |> Map.new(&{to_string(&1.name), plain(Map.get(record, &1.name))})

      false ->
        record |> Map.from_struct() |> plain()
    end
  end

  def fields(record) when is_map(record), do: plain(record)

  defp plain(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp plain(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at)
  defp plain(%Date{} = at), do: Date.to_iso8601(at)
  defp plain(%Decimal{} = number), do: Decimal.to_string(number)
  defp plain(%Ash.CiString{} = text), do: to_string(text)
  defp plain(%_struct{}), do: nil

  defp plain(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), plain(value)} end)

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(atom) when is_atom(atom) and atom not in [nil, true, false], do: to_string(atom)
  defp plain(value), do: value

  @doc """
  Sends the named signal `name` on `site_id` (#15, "A signal"): every trigger of the site that
  listens on it gets a `:hear` job with `payload` and `event_id` (`opts`), and so starts its
  workflow. For another extension or a step: `MishkaAutomation.signal/4`. Answers how many
  triggers were queued.
  """
  @spec signal(String.t(), String.t(), map(), keyword()) :: non_neg_integer()
  def signal(site_id, name, payload \\ %{}, opts \\ []),
    do: heard_on(site_id, "signal", name, opts[:event_id], payload)

  @doc """
  How many workflows of `site_id` start by each kind in `keys`, by their first trigger (the
  builder's row, `from_draft`, not removed), as `%{key => count}`: one read with one filtered
  count per kind, as `MishkaAutomation.Run.List.tiles/2` reads its tiles, each count named by
  the kind's `MishkaAutomation.TriggerType` module. A key no type is registered for, and every
  kind with no site, is 0.
  """
  @spec kind_counts(String.t() | nil, [String.t()]) :: %{String.t() => non_neg_integer()}
  def kind_counts(nil, keys), do: Map.new(keys, &{&1, 0})
  def kind_counts(_site_id, []), do: %{}

  def kind_counts(site_id, keys) do
    first = Ash.Query.filter(Trigger, from_draft == true and is_nil(removed_at))

    named =
      for key <- keys, {:ok, module} <- [type(key)], do: {key, module}

    aggregates =
      for {key, module} <- named,
          do: {module, :count, query: Ash.Query.filter(first, type == ^key)}

    counts = aggregated(first, aggregates, site_id)

    by_key = Map.new(named, fn {key, module} -> {key, Map.get(counts, module) || 0} end)
    Map.new(keys, &{&1, Map.get(by_key, &1, 0)})
  end

  defp aggregated(_query, [], _site_id), do: %{}

  defp aggregated(query, aggregates, site_id) do
    {:ok, counts} = Ash.aggregate(query, aggregates, tenant: site_id, authorize?: false)
    counts
  end

  @doc "The CMS events a trigger may start on (`MishkaAutomation.Triggers.Events.options/0`)."
  @spec event_options() :: [{String.t(), String.t()}]
  def event_options, do: Events.options()

  @doc """
  Makes the workflow's builder row follow its draft's trigger card, as the workflow goes live
  (`MishkaAutomation.Resources.Changes.SyncTriggers`): made the first time, then its type and
  settings follow the card; its switch, secret and times stay. A card of a type that is not
  installed (a chat message while chat is off) hides the row.
  """
  @spec sync(MishkaAutomation.Workflow.t()) :: :ok | {:error, term()}
  def sync(workflow) do
    card = card(workflow.draft)

    row =
      Trigger
      |> Ash.Query.filter(workflow_id == ^workflow.id and from_draft == true)
      |> Ash.read_one!(tenant: workflow.site_id, authorize?: false)

    case {type(card["type"]), row} do
      {:error, nil} ->
        :ok

      {:error, row} ->
        follow(row, %{type: row.type, settings: row.settings, removed_at: DateTime.utc_now()})

      {{:ok, _module}, nil} ->
        Trigger
        |> Ash.Changeset.for_create(
          :sync,
          %{
            workflow_id: workflow.id,
            type: card["type"],
            settings: card["settings"] || %{},
            from_draft: true
          },
          tenant: workflow.site_id,
          context: @engine
        )
        |> Ash.create()
        |> done()

      {{:ok, _module}, row} ->
        follow(row, %{type: card["type"], settings: card["settings"] || %{}, removed_at: nil})
    end
  end

  defp follow(row, attributes) do
    row
    |> Ash.Changeset.for_update(:follow, attributes, context: @engine)
    |> Ash.update()
    |> done()
  end

  defp done({:ok, _row}), do: :ok
  defp done({:error, error}), do: {:error, error}

  @doc "The trigger card a draft keeps, or a trigger by hand when it keeps none."
  @spec card(map() | nil) :: map()
  def card(%{"trigger" => %{"type" => type} = trigger}) when is_binary(type), do: trigger
  def card(_draft), do: %{"type" => "manual"}

  @doc "Whether the draft's card differs from what the builder's row holds now: a change not live yet."
  @spec card_changed?(map() | nil, Trigger.t() | nil) :: boolean()
  def card_changed?(_draft, nil), do: false

  def card_changed?(draft, row) do
    card = card(draft)

    card["type"] != row.type or
      Map.reject(card["settings"] || %{}, fn {_key, value} -> is_nil(value) end) !=
        Map.take(row.settings, Map.keys(card["settings"] || %{}))
  end
end
