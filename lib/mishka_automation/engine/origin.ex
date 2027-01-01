# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Origin do
  @moduledoc """
  Where a write came from (#147): `%{workflow_id:, run_id:, depth:}`, the run that made it and its
  place in a chain of workflows that start each other. A run a person or a schedule started is at
  depth 0; a run that a CMS event carrying an origin, or a "Send a signal" step, started is one
  deeper than the run before it. The run keeps its depth as `signal_depth`, which counts events
  and signals together.

  The engine hands every step its run's origin in its context (`:origin`,
  `MishkaAutomation.Engine.Step.given/2`), and a step type that writes through Ash passes it on
  with `opts/2`:

      Ash.update(changeset, Origin.opts(context, actor: context.actor))

  which puts `context: %{shared: %{automation_origin: origin}}` in the options. Ash hands the
  shared context on to the actions a write runs inside it, and the core's notifier and before
  hook put it in the `meta` of every event they fire (`meta.origin`), so the CMS event trigger
  tells a run's own write from a person's (`MishkaAutomation.Triggers.Taps`). Neither the actor
  (a run acts as a real person, whose own edit must start workflows) nor the process dictionary
  (a step may write from another process) carries it.

  ## The two rules

    * **Same workflow: skipped.** An event a run of a workflow caused does not start that
      workflow again (`MishkaAutomation.Resources.Actions.Fire`), unless its trigger says
      `own_changes: "start"`. Its signal is stored as `skipped` with `same_workflow_note/0`.
    * **Too deep: nothing starts.** An event whose next run would be deeper than the site's
      `runs.event_depth` (`limit/1`, 3 unless set, never above its ceiling) starts nothing, read
      in the tap with no query (`too_deep/2`).

  Each refused hop emits `[:mishka_cms, :automation_trigger, :loop_stopped]` (`stopped_event/0`)
  once, with the metadata `:site_id`, `:event`, `:workflow_id` (nil for a hop the tap refused,
  before any trigger is read), `:origin_workflow_id`, `:origin_run_id`, `:depth`, `:limit` and
  `:reason` (`:same_workflow` or `:too_deep`), and writes one `Logger.warning` line.

  ## Across HTTP: the site's own address

  A "Call a web address" step whose address is the site's own host (`own_address?/2`, read from
  the core's site cache as the request's host would be, no query) sends its run's origin in the
  `x-mishka-origin` header (`header/0`), signed with `sign/2`: a `Phoenix.Token` (HMAC-SHA256)
  under a key derived from the server's `secret_key_base` and the site's id, so no key is kept in
  plain text and one site's header never checks out on another. The webhook receiver trusts it
  only when `verify/2` checks it out, at most five minutes old; a missing, forged, old or other
  site's header is ignored and the call starts a new chain at depth 0. A trusted origin goes on
  with the call (`MishkaAutomation.Trigger :hear`): the same-workflow rule and the depth rule hold
  as for a CMS event, the depth one in the fire (`not_too_deep/3`), a durable one stored as a
  `skipped` signal with `too_deep_note/0`.

  The site's API trusts the same header by the same rules (`MishkaAutomation.Hooks.ApiOrigin`): the
  origin goes into the request's Ash context, so a change made through JSON:API or GraphQL fires its
  CMS event with the run's origin, as a step's own write does. So does the MCP hub
  (`MishkaAutomationWeb.Hub.HubController`).

  Any other address of the site, an extension's own controller for one, gets the header and does not
  read it: what it changes starts a new chain, so the builder's Audit warns about a step that calls
  one (`keeps_chain?/1`, `MishkaAutomation.Workflow.Definition.warnings/2`, `own_address`).

  The marks of words from outside that the step read go with it (`touched`, ADR 0100), on every one of
  these ways, so the run it starts knows whose words it was handed.

  An extension's code that runs inside a step hands the origin on itself: `origin:` of
  `MishkaAutomation.API.start_run/5` and `signal/4`.

  ## A run reads nothing that is one person's alone

  A run acts for a person, and other people read what it hands on, so what belongs to that person
  alone (a personal note, their notebook, their captures, their agent keys) is not read in a run
  (ADR 0037, point 11). The records' own read policies say so
  (`MishkaAutomation.Resources.Checks.KnowledgeReach`, `MishkaAutomation.Resources.Checks.OwnRow`),
  and `in_run?/2` tells them where a read comes from, by either of two:

    * the actor a step is handed (`MishkaAutomation.Engine.Step.given/2`, a memory run's too) is
      marked with the run's origin (`acting/2`), so a step type that reads with nothing but its
      `context.actor` is covered, whatever it reads through: a relation, a count, an aggregate or
      a filter;
    * the read's shared context holds an origin (`opts/2`), as a call to the hub or the API has it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Runtime.OriginValidator
  alias MishkaCmsCore.Runtime.Plugs.SiteLookupPlug

  @stopped [:mishka_cms, :automation_trigger, :loop_stopped]
  @key :automation_origin
  @acts_in :automation_acts_in_run
  @header "x-mishka-origin"
  @salt "mishka automation origin "
  @max_age 300

  @typedoc "Where a write came from, with the marks of what its step read (`MishkaAutomation.Guard.Words`), when it read any."
  @type t :: %{
          required(:workflow_id) => String.t(),
          required(:run_id) => String.t(),
          required(:depth) => non_neg_integer(),
          optional(:touched) => [Words.mark()],
          optional(:vouched) => [Words.mark()]
        }

  @doc "Attach to it to hear a hop of a chain refused (see the moduledoc)."
  @spec stopped_event() :: [atom()]
  def stopped_event, do: @stopped

  @doc "The origin of a write `run` makes: its workflow, its id and its depth (`signal_depth`)."
  @spec of_run(map()) :: t()
  def of_run(run),
    do: %{workflow_id: run.workflow_id, run_id: run.id, depth: Map.get(run, :signal_depth) || 0}

  @doc "`origin` with the marks of what its step read; `origin` itself when it read none."
  @spec marked(t(), [Words.mark()]) :: t()
  def marked(origin, []), do: origin
  def marked(origin, marks), do: Map.put(origin, :touched, marks)

  @doc """
  `origin` with the marks a person vouched for in this run (`MishkaAutomation.Guard.Floor`). They are of this run alone:
  `from/1`, which every way to another run goes through, leaves them out.
  """
  @spec vouched(t(), [Words.mark()]) :: t()
  def vouched(origin, []), do: origin
  def vouched(origin, marks), do: Map.put(origin, :vouched, marks)

  @doc "The marks an origin carries."
  @spec touched(t() | nil) :: [Words.mark()]
  def touched(%{touched: marks}), do: marks
  def touched(_none), do: []

  @doc """
  The Ash options a step's write passes, with its context's origin in the shared context, `opts`
  kept (a `:context` of its own is merged); `opts` unchanged when the context holds no origin.
  """
  @spec opts(map(), keyword()) :: keyword()
  def opts(context, opts \\ []) do
    case from(context[:origin]) do
      nil ->
        opts

      origin ->
        Keyword.update(opts, :context, shared(%{}, origin), &shared(&1, origin))
    end
  end

  defp shared(context, origin),
    do: Map.update(context, :shared, %{@key => origin}, &Map.put(&1 || %{}, @key, origin))

  @doc "An Ash context (`nil` is an empty one) with `origin` in its shared part, the rest of it kept."
  @spec put(map() | nil, t()) :: map()
  def put(context, origin), do: shared(context || %{}, origin)

  @doc """
  An origin read from what carried it (an event's `meta.origin`, a job's arguments, a step's
  context), with atom or string keys; nil when it is not one.
  """
  @spec from(term()) :: t() | nil
  def from(%{workflow_id: workflow_id, run_id: run_id, depth: depth} = given)
      when is_binary(workflow_id) and is_binary(run_id) and is_integer(depth) and depth >= 0,
      do:
        marked(
          %{workflow_id: workflow_id, run_id: run_id, depth: depth},
          Words.from(given[:touched])
        )

  # A job's arguments come back from JSON with string keys.
  def from(%{"workflow_id" => workflow_id, "run_id" => run_id, "depth" => depth} = given),
    do:
      from(%{
        workflow_id: workflow_id,
        run_id: run_id,
        depth: depth,
        touched: given["touched"]
      })

  def from(_given), do: nil

  @doc """
  `actor` marked as the person the run `run_id` acts for, in the struct's own metadata: the same
  person with the same permissions, whose reads `in_run?/2` knows. `origin` is the run's
  (`of_run/1`) or any map with its `run_id`; none, or no person, answers `actor` as it is. No query.
  """
  @spec acting(actor, map() | nil) :: actor when actor: map() | nil
  def acting(%{__metadata__: %{}} = actor, %{run_id: run_id}) when is_binary(run_id),
    do: Ash.Resource.put_metadata(actor, @acts_in, run_id)

  def acting(actor, _origin), do: actor

  @doc """
  Whether a read or a write of `actor` comes from a run: the actor is one a run acts for
  (`acting/2`), or the shared context of `asked` holds an origin. `asked` is what a policy check is
  handed (an authorizer), a query, a changeset or an action's input, or nil.
  """
  @spec in_run?(map() | nil, map() | nil) :: boolean()
  def in_run?(actor, asked \\ nil)
  def in_run?(%{__metadata__: %{@acts_in => _run_id}}, _asked), do: true
  def in_run?(_actor, %{subject: %{context: context}}), do: carried?(context)
  def in_run?(_actor, %{context: context}), do: carried?(context)
  def in_run?(_actor, _nothing_asked), do: false

  defp carried?(%{shared: %{@key => %{}}}), do: true
  defp carried?(_context), do: false

  @doc "The origin an event's `meta` carries (`meta.origin`, put by the core), or nil."
  @spec of_meta(map() | nil) :: t() | nil
  def of_meta(%{origin: origin}), do: from(origin)
  def of_meta(_meta), do: nil

  @doc "The origin an Ash context carries in its shared part (`put/2`), or nil."
  @spec of_context(map() | nil) :: t() | nil
  def of_context(%{shared: %{@key => origin}}), do: from(origin)
  def of_context(_context), do: nil

  @doc "The depth of the run an event with `origin` starts: one more than its own, 0 for none."
  @spec next_depth(t() | nil) :: non_neg_integer()
  def next_depth(nil), do: 0
  def next_depth(%{depth: depth}), do: depth + 1

  @doc """
  How deep a chain of workflows of `site_id` may grow: the site's `runs.event_depth`, never above
  the `event_depth` ceiling. The settings cache and the limits event, no query.
  """
  @spec limit(String.t() | nil) :: non_neg_integer()
  def limit(site_id) do
    %{runs: runs, ceilings: ceilings} = Defaults.get(site_id)
    min(Map.get(runs, :event_depth, 3), Map.get(ceilings, :event_depth, 10))
  end

  @doc """
  `{:too_deep, depth, limit}` when the run an event with `origin` would start is deeper than
  `limit`, else `:ok`; an event with no origin is never too deep.
  """
  @spec too_deep(t() | nil, non_neg_integer()) :: :ok | {:too_deep, pos_integer(), integer()}
  def too_deep(nil, _limit), do: :ok

  def too_deep(origin, limit) do
    case next_depth(origin) do
      depth when depth > limit -> {:too_deep, depth, limit}
      _within -> :ok
    end
  end

  @doc "Whether an event with `origin` was caused by a run of `workflow_id` itself."
  @spec own?(t() | nil, String.t()) :: boolean()
  def own?(%{workflow_id: workflow_id}, workflow_id), do: true
  def own?(_origin, _workflow_id), do: false

  @doc "The request header a call to the site's own address carries its run's origin in."
  @spec header() :: String.t()
  def header, do: @header

  @doc """
  `origin` signed for `site_id`'s own address (see the moduledoc): only `verify/2` with the same
  site reads it back, for five minutes.
  """
  @spec sign(t(), String.t()) :: String.t()
  def sign(origin, site_id) when is_binary(site_id) do
    data = %{
      "workflow_id" => origin.workflow_id,
      "run_id" => origin.run_id,
      "depth" => origin.depth,
      "touched" => touched(origin)
    }

    Phoenix.Token.sign(endpoint(), @salt <> site_id, data)
  end

  @doc """
  The origin a header made by `sign/2` for `site_id` holds; nil when there is none, or it is
  forged, older than five minutes or signed for another site.
  """
  @spec verify(term(), term()) :: t() | nil
  def verify(token, site_id) when is_binary(token) and is_binary(site_id) do
    case Phoenix.Token.verify(endpoint(), @salt <> site_id, token, max_age: @max_age) do
      {:ok, data} -> from(data)
      {:error, _unreadable} -> nil
    end
  end

  def verify(_token, _site_id), do: nil

  @doc """
  Whether `url`'s host names `site_id` itself, as a request to it would be read
  (`MishkaCmsCore.Runtime.Plugs.SiteLookupPlug.site_for/1`, the core's site cache, no query), on
  the port of the site: 80, 443 or the endpoint's own. Another port of that host is another server.
  """
  @spec own_address?(term(), term()) :: boolean()
  def own_address?(url, site_id) when is_binary(url) and is_binary(site_id) do
    with %URI{host: host, port: port} when is_binary(host) <- URI.parse(url),
         true <- port in [nil, 80, 443] or port == URI.parse(endpoint().url()).port,
         name when is_binary(name) <- OriginValidator.host_name(host),
         {:ok, %{id: ^site_id}} <- SiteLookupPlug.site_for(name) do
      true
    else
      _elsewhere -> false
    end
  end

  def own_address?(_url, _site_id), do: false

  # Where the site's webhook, hub and API are mounted (`MishkaAutomationWeb.Routes`, the host).
  @chained ~w(/webhooks/automation/ /mcp/ /api/json/ /gql/)

  @doc """
  Whether a call to `url`, an address of the site itself, keeps its run's chain: the site's webhooks,
  its MCP hub, its JSON:API and its GraphQL.

      Origin.keeps_chain?("https://shop.example.com/api/json/pages")
      #=> true
      Origin.keeps_chain?("https://shop.example.com/shop/import")
      #=> false
  """
  @spec keeps_chain?(String.t()) :: boolean()
  def keeps_chain?(url) when is_binary(url) do
    path = URI.parse(url).path || "/"
    String.starts_with?(path <> "/", @chained)
  end

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)

  @doc "The sentence a call a chain too deep did not start is stored with."
  @spec too_deep_note() :: String.t()
  def too_deep_note,
    do: gettext("A chain of workflows that start each other was deeper than the site allows.")

  @doc "The sentence a signal a run's own change did not start is stored with."
  @spec same_workflow_note() :: String.t()
  def same_workflow_note, do: gettext("This workflow's own change did not start it again.")

  @doc """
  `:ok` unless the event of `origin` was made by a run of `workflow_id`, the trigger's own, and
  `trigger` does not say `own_changes: "start"`: then the hop is told (`stopped/1`, reason
  `:same_workflow`) and the answer is `{:skipped, same_workflow_note()}`. A durable fire
  (`MishkaAutomation.Resources.Actions.Fire`) and a memory one (`MishkaAutomation.Memory.Fire`)
  both ask it.
  """
  @spec not_own(map(), String.t(), t() | nil) :: :ok | {:skipped, String.t()}
  def not_own(_trigger, _workflow_id, nil), do: :ok
  def not_own(%{settings: %{"own_changes" => "start"}}, _workflow_id, _origin), do: :ok

  def not_own(trigger, workflow_id, origin) do
    case own?(origin, workflow_id) do
      true ->
        stopped(%{
          site_id: trigger.site_id,
          event: trigger.settings["event"] || trigger.type,
          workflow_id: workflow_id,
          origin: origin,
          depth: next_depth(origin),
          limit: limit(trigger.site_id),
          reason: :same_workflow
        })

        {:skipped, same_workflow_note()}

      false ->
        :ok
    end
  end

  @doc """
  `:ok` unless the run an event with `origin` would start for `trigger`'s workflow `workflow_id`
  is deeper than the site allows (`too_deep/2`): then the hop is told (`stopped/1`, reason
  `:too_deep`) and the answer is `{:skipped, too_deep_note()}`. A CMS event's tap refuses such a
  hop before any trigger is read; a call to the site's own webhook from one of its runs reaches a
  fire with its origin, so a durable fire (`MishkaAutomation.Resources.Actions.Fire`) and a memory
  one (`MishkaAutomation.Memory.Fire`) both ask it.
  """
  @spec not_too_deep(map(), String.t(), t() | nil) :: :ok | {:skipped, String.t()}
  def not_too_deep(_trigger, _workflow_id, nil), do: :ok

  def not_too_deep(trigger, workflow_id, origin) do
    case too_deep(origin, limit(trigger.site_id)) do
      :ok ->
        :ok

      {:too_deep, depth, limit} ->
        stopped(%{
          site_id: trigger.site_id,
          event: trigger.settings["event"] || trigger.type,
          workflow_id: workflow_id,
          origin: origin,
          depth: depth,
          limit: limit,
          reason: :too_deep
        })

        {:skipped, too_deep_note()}
    end
  end

  @doc """
  Says once that a hop was refused (see the moduledoc): the telemetry event and one warning line.
  `facts` holds `:site_id`, `:event`, `:workflow_id`, `:origin`, `:depth`, `:limit` and `:reason`.
  """
  @spec stopped(map()) :: :ok
  def stopped(%{origin: origin, reason: reason} = facts) do
    :telemetry.execute(@stopped, %{}, %{
      site_id: facts.site_id,
      event: facts.event,
      workflow_id: facts[:workflow_id],
      origin_workflow_id: origin.workflow_id,
      origin_run_id: origin.run_id,
      depth: facts.depth,
      limit: facts.limit,
      reason: reason
    })

    Logger.warning(fn -> line(reason, facts, origin) end)
  end

  defp line(:same_workflow, facts, origin),
    do:
      "automation: #{facts.event} on site #{facts.site_id} did not start workflow " <>
        "#{facts.workflow_id}: it was caused by its own run #{origin.run_id}"

  defp line(:too_deep, facts, origin),
    do:
      "automation: #{facts.event} on site #{facts.site_id} started nothing: it was caused by " <>
        "run #{origin.run_id} of workflow #{origin.workflow_id}, and a run it started would be " <>
        "#{facts.depth} deep in a chain of workflows, over the site's #{facts.limit}"
end
