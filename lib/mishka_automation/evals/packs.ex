# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Packs do
  @moduledoc """
  The packs of checks of a site (#337): those plugins bring (`MishkaAutomation.Evals.Pack`, each with
  the checks that name it) and those made on the site, with what the site added to one and whether it
  switched one off (`MishkaAutomation.CheckPack`).

  A step uses a pack with one line of its checks, `%{"check" => "pack:content", "options" =>
  %{"profile" => "standard"}}` (`ref/2`). The line is opened when the step runs (`expand/2`), so a check
  that joins a pack is on in every step that uses it at once, with nothing to publish. A step that
  uses no pack reads nothing here; one that does costs one query.

  A pack may hold checks of code too (`MishkaAutomation.Coding.Check`, those that name it). They run
  where the step's work is (`runs: :place`), never here: the step asks for them (`placed/2`) and says
  what they found (`c:MishkaAutomation.StepType.place_checks/2`).

  A pack that is switched off runs none of its checks and the step's log says so. One that is gone
  leaves its line as it is, so the step waits for a person as for any check nobody can ask.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{CheckPack, Plugins, Scope, Workflow}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Evals.{Grader, Profile}
  alias MishkaAutomation.Helpers.Reads

  @ref "pack:"
  @made "made."
  # What the entry of a step's own check begins with, where a pack's has the pack.
  @own "step"
  @profiles ~w(light standard strict)
  @strictest ~w(hold ask note)
  # An option that says what a check does without it.
  @unsaid [{"path", "output"}]

  @typedoc """
  One check of a pack: `check` is its grader's key, `id` its own when the site made it. `from` and
  `when_fails` are what it does on this site, `own` what its pack brought it with, and `set` what the
  site keeps of the change (`overrides` of `MishkaAutomation.CheckPack`), nil for none.
  """
  @type check :: %{
          id: String.t(),
          check: String.t(),
          name: String.t(),
          about: String.t() | nil,
          kind: atom(),
          cost: atom(),
          from: atom(),
          options: map(),
          when_fails: String.t(),
          timeout_seconds: pos_integer(),
          made: map() | nil,
          there?: boolean(),
          runs: :step | :place,
          security: boolean(),
          own: %{from: atom(), when_fails: String.t()},
          set: map() | nil
        }

  @typedoc "A pack as the page and the engine read it."
  @type t :: %{
          key: String.t(),
          name: String.t(),
          about: String.t() | nil,
          icon: String.t(),
          made?: boolean(),
          source: %{app: atom() | nil, version: String.t() | nil} | nil,
          off: %{at: DateTime.t(), reason: String.t()} | nil,
          profile: atom(),
          projects: [String.t()],
          checks: [check()],
          row: struct() | nil
        }

  @doc "The profiles, as a step's line names them."
  @spec profiles() :: [String.t()]
  def profiles, do: @profiles

  @doc """
  The line a step uses the pack `key` with.

      iex> MishkaAutomation.Evals.Packs.ref("content", "light")
      %{"check" => "pack:content", "options" => %{"profile" => "light"}, "when_fails" => "hold"}
  """
  @spec ref(String.t(), String.t()) :: map()
  def ref(key, profile) when profile in @profiles,
    do: %{"check" => key(key), "options" => %{"profile" => profile}, "when_fails" => "hold"}

  @doc """
  The pack a line of a step names with its profile, or nil for a check of the step's own.

      iex> MishkaAutomation.Evals.Packs.named(%{"check" => "pack:content", "options" => %{"profile" => "strict"}})
      {"content", "strict"}
      iex> MishkaAutomation.Evals.Packs.named(%{"check" => "text.links"})
      nil
  """
  @spec named(map()) :: {String.t(), String.t()} | nil
  def named(%{"check" => @ref <> key} = line) do
    given = (line["options"] || %{})["profile"]
    {key, if(given in @profiles, do: given, else: "standard")}
  end

  def named(_check), do: nil

  @doc "What a line of a step names the pack `key` with."
  @spec key(String.t()) :: String.t()
  def key(key), do: @ref <> key

  @doc "Whether a line may name the pack `key`: one a plugin brings, or one made on a site."
  @spec may_name?(String.t()) :: boolean()
  def may_name?(@made <> _id), do: true
  def may_name?(key), do: match?({:ok, _pack}, Plugins.fetch(:check_packs, key))

  @doc "The key of a new pack of a site."
  @spec made_key() :: String.t()
  def made_key, do: @made <> Ash.UUID.generate()

  ## Reading

  @doc "Every pack of `site_id`, the plugins' first: one query, read as the system."
  @spec all(String.t()) :: [t()]
  def all(site_id) do
    rows =
      CheckPack
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.key, &1})

    brought = for module <- Plugins.all(:check_packs), do: Plugins.key(module)

    made =
      rows
      |> Map.drop(brought)
      |> Map.values()
      |> Enum.filter(& &1.name)
      |> Enum.sort_by(& &1.inserted_at, DateTime)

    Enum.map(brought, &pack(&1, rows[&1])) ++ Enum.map(made, &pack(&1.key, &1))
  end

  @doc "The packs `keys` of `site_id` by their key; one that is gone is left out. One query."
  @spec fetch([String.t()], String.t()) :: %{String.t() => t()}
  def fetch(keys, site_id) do
    rows =
      CheckPack
      |> Ash.Query.filter(key in ^keys)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.key, &1})

    for key <- Enum.uniq(keys),
        named?(rows[key]) or match?({:ok, _pack}, Plugins.fetch(:check_packs, key)),
        into: %{},
        do: {key, pack(key, rows[key])}
  end

  @doc "The packs among `keys` that a plugin brings, as it brings them: no query, so with nothing a site added or switched off."
  @spec brought([String.t()]) :: %{String.t() => t()}
  def brought(keys) do
    for key <- Enum.uniq(keys),
        match?({:ok, _pack}, Plugins.fetch(:check_packs, key)),
        into: %{},
        do: {key, pack(key, nil)}
  end

  @doc "Every pack a plugin brings, as it brings it (`brought/1`)."
  @spec shipped() :: [t()]
  def shipped do
    keys = for module <- Plugins.all(:check_packs), do: Plugins.key(module)
    packs = brought(keys)
    Enum.map(keys, &packs[&1])
  end

  @doc "The keys of the packs the lines `checks` name."
  @spec keys([map()]) :: [String.t()]
  def keys(checks),
    do: for(check <- checks, {key, _profile} <- List.wrap(named(check)), uniq: true, do: key)

  @doc """
  The site's row of the pack `key` for `actor` to change: a made pack's own, a plugin's made the
  first time. On the site `actor` works on.
  """
  @spec row(String.t(), map()) :: {:ok, CheckPack.t()} | {:error, term()}
  def row(@made <> _id = key, %{site_id: site_id} = actor),
    do: Ash.get(CheckPack, [key: key], actor: actor, tenant: site_id)

  def row(key, %{site_id: site_id} = actor),
    do: Scope.create(CheckPack, :own, %{key: key}, actor, site_id)

  defp named?(%{name: "" <> _name}), do: true
  defp named?(_none), do: false

  defp pack(key, row) do
    base =
      case Plugins.fetch(:check_packs, key) do
        {:ok, module} -> brought(key, module)
        :error -> made(key, row)
      end

    base
    |> Map.merge(%{off: off(row), row: row})
    |> Map.update!(:checks, &Enum.map(&1 ++ added(row), fn check -> set(check, row) end))
  end

  @doc "The pack a site's `row` is of, with what the site added and set."
  @spec of_row(CheckPack.t()) :: t()
  def of_row(%{key: key} = row), do: pack(key, row)

  # What the site set on the check: a later profile, or that it only writes down. Never more than its own.
  defp set(%{id: id, from: from, when_fails: does} = check, row) do
    set = row && row.overrides[id]
    own = Map.merge(check, %{own: %{from: from, when_fails: does}, set: set})

    case set do
      nil -> own
      %{} -> %{own | from: latest(from, set["from"]), when_fails: set["when_fails"] || does}
    end
  end

  defp latest(own, nil), do: own

  defp latest(own, name) do
    from = Profile.named(name)
    if later?(from, own), do: from, else: own
  end

  @doc """
  Whether the profile `a` has more checks on than `b`.

      iex> {MishkaAutomation.Evals.Packs.later?(:strict, :light), MishkaAutomation.Evals.Packs.later?(:light, :light)}
      {true, false}
  """
  @spec later?(atom(), atom()) :: boolean()
  def later?(a, b), do: rank(a) > rank(b)

  defp brought(key, module) do
    info = module.info()
    app = Application.get_application(module)

    %{
      key: key,
      name: info.label,
      about: info.summary,
      icon: Plugins.values(module).icon,
      made?: false,
      source: %{app: app, version: app && to_string(Application.spec(app, :vsn))},
      profile: :standard,
      projects: [],
      checks: joined(key) ++ asked(module)
    }
  end

  defp joined(key) do
    for(
      grader <- Plugins.all(:checks),
      Plugins.values(grader).pack == key,
      do: check(grader, %{})
    ) ++
      for %{pack: ^key} = check <- Checks.all(), do: of_code(check)
  end

  # Its seconds are what it may cost.
  defp of_code(check),
    do: %{
      id: check.key,
      check: check.key,
      name: check.label,
      about: check.summary,
      kind: check.kind,
      cost: :free,
      from: from(nil, check.profiles),
      options: %{},
      when_fails: "hold",
      timeout_seconds: check.seconds,
      made: nil,
      there?: true,
      runs: :place,
      security: check.security
    }

  # What the pack asks with options of its own: it is the plugin's, so nobody takes it out.
  defp asked(module) do
    case function_exported?(module, :checks, 0) do
      true ->
        for {line, place} <- Enum.with_index(module.checks(), 1),
            do: Map.merge(added_check(line), %{id: "own.#{place}", made: nil})

      false ->
        []
    end
  end

  defp made(key, row),
    do: %{
      key: key,
      name: row.name,
      about: row.note,
      icon: "layers",
      made?: true,
      source: nil,
      profile: row.profile,
      projects: row.project_ids,
      checks: []
    }

  defp off(%{off_at: %DateTime{} = at, off_reason: reason}), do: %{at: at, reason: reason}
  defp off(_on), do: nil

  defp added(nil), do: []
  defp added(%{checks: checks}), do: Enum.map(checks, &added_check/1)

  defp added_check(%{"check" => key} = made) do
    case Plugins.fetch(:checks, key) do
      {:ok, grader} -> check(grader, made)
      :error -> gone(made)
    end
  end

  defp check(grader, made) do
    values = Plugins.values(grader)
    info = grader.info()

    %{
      id: made["id"] || values.key,
      check: values.key,
      name: made["name"] || info.label,
      about: info.summary,
      kind: values.kind,
      cost: values.cost,
      from: from(made["from"], values.profiles),
      options: made["options"] || %{},
      when_fails:
        made["when_fails"] || if(Grader.source(grader) == :judge, do: "ask", else: "hold"),
      timeout_seconds: made["timeout_seconds"] || 30,
      made: if(made["id"], do: made),
      there?: true,
      runs: :step,
      security: values.security
    }
  end

  defp gone(made),
    do: %{
      id: made["id"],
      check: made["check"],
      name: made["name"],
      about: nil,
      kind: :rule,
      cost: :free,
      from: from(made["from"], []),
      options: made["options"] || %{},
      when_fails: made["when_fails"] || "hold",
      timeout_seconds: made["timeout_seconds"] || 30,
      made: made,
      there?: false,
      runs: :step,
      security: made["security"] == true
    }

  defp from("light", _profiles), do: :light
  defp from("standard", _profiles), do: :standard
  defp from("strict", _profiles), do: :strict
  defp from(_none, profiles), do: Enum.find(Profile.names(), :strict, &(&1 in profiles))

  @doc "Whether `check` is on in `profile`."
  @spec on?(check(), atom() | String.t()) :: boolean()
  def on?(%{from: from}, profile), do: rank(from) <= rank(profile)

  defp rank(profile), do: Enum.find_index(@profiles, &(&1 == to_string(profile))) || 1

  @doc """
  How many checks of each pack `checks` name run on the profile their line is on, of `packs`: the
  form of a step says it under them. One that is switched off runs none.
  """
  @spec running([map()], [t()]) :: [
          %{name: String.t(), on: non_neg_integer(), all: non_neg_integer(), profile: atom()}
        ]
  def running(checks, packs) do
    for check <- checks,
        {key, profile} <- List.wrap(named(check)),
        pack = Enum.find(packs, &(&1.key == key)) do
      on = if pack.off, do: 0, else: Enum.count(pack.checks, &on?(&1, profile))
      %{name: pack.name, on: on, all: length(pack.checks), profile: Profile.named(profile)}
    end
  end

  ## Running

  @doc """
  The checks of a step with each pack's line opened, in their order, and the names of the packs that
  are switched off. A check of a pack carries `"pack"`, its `"name"` and, for one the site made, its
  `"id"` and since when it is there (`"since"`).

  The same check with the same options in two packs is asked once: it has the name the first gives it,
  does the strictest of what they do when it fails, and counts for both (`"asked_in"`, `asked_in/1`).
  """
  @spec expand([map()], String.t()) :: {[map()], [String.t()]}
  def expand(checks, site_id) do
    case keys(checks) do
      [] -> {checks, []}
      keys -> opened(checks, fetch(keys, site_id))
    end
  end

  defp opened(checks, packs) do
    {lines, off} =
      Enum.map_reduce(checks, [], fn check, off -> line(named(check), check, packs, off) end)

    {lines |> Enum.concat() |> once(), Enum.reverse(off)}
  end

  defp once(checks) do
    same = Enum.group_by(checks, &asks/1)

    checks
    |> Enum.uniq_by(&asks/1)
    |> Enum.map(&merged(&1, same[asks(&1)]))
  end

  # A line of the step's own is never taken for a pack's.
  defp asks(%{"pack" => _key} = check) do
    options = Map.reject(check["options"] || %{}, &(&1 in @unsaid or elem(&1, 1) in [nil, ""]))
    {:pack, check["check"], options}
  end

  defp asks(check), do: check

  defp merged(%{"pack" => _key} = check, [_one, _two | _more] = same) do
    Map.merge(check, %{
      "asked_in" => same |> Enum.flat_map(& &1["asked_in"]) |> Enum.uniq(),
      "when_fails" =>
        Enum.find(@strictest, &(&1 in Enum.map(same, fn one -> one["when_fails"] end))),
      "timeout_seconds" => same |> Enum.map(& &1["timeout_seconds"]) |> Enum.max()
    })
  end

  defp merged(check, _same), do: check

  defp line(nil, check, _packs, off), do: {[check], off}

  defp line({key, profile}, check, packs, off) do
    case packs[key] do
      nil -> {[check], off}
      %{off: %{}} = pack -> {[], [pack.name | off]}
      pack -> {on(pack, profile), off}
    end
  end

  defp on(pack, profile) do
    for check <- pack.checks, check.runs == :step, on?(check, profile) do
      %{
        "check" => check.check,
        "options" => check.options,
        "when_fails" => check.when_fails,
        "timeout_seconds" => check.timeout_seconds,
        "pack" => pack.key,
        "asked_in" => [pack.key, entry(pack.key, check.id)],
        "name" => check.name,
        "id" => check.made && check.id,
        "since" => check.made && check.made["added_at"]
      }
    end
  end

  @doc """
  What the check `id` of the pack `pack` is called in an address, and in what a step check and a finding
  keep of where they come from (`asked_in`). It stays when the check or its pack gets another name.

      iex> MishkaAutomation.Evals.Packs.entry("content", "text.alt_text")
      "content/text.alt_text"
  """
  @spec entry(String.t(), String.t()) :: String.t()
  def entry(pack, id), do: pack <> "/" <> id

  @doc """
  The pack and the id of the check an entry names, or nil for one of a step's own or for other words.

      iex> MishkaAutomation.Evals.Packs.of_entry("content/text.alt_text")
      {"content", "text.alt_text"}
      iex> MishkaAutomation.Evals.Packs.of_entry("step/text.links")
      nil
  """
  @spec of_entry(String.t()) :: {String.t(), String.t()} | nil
  def of_entry(entry) do
    case String.split(entry, "/", parts: 2) do
      [@own, _check] -> nil
      [pack, id] when pack != "" and id != "" -> {pack, id}
      _other_words -> nil
    end
  end

  @doc """
  The packs a line was asked for and its entry in each; for a check of the step's own one entry, which
  says the `name` too when a person's words make it another check.

      iex> MishkaAutomation.Evals.Packs.asked_in(%{"check" => "text.alt_text", "pack" => "content"}, "Alt text")
      ["content", "content/text.alt_text"]
      iex> MishkaAutomation.Evals.Packs.asked_in(%{"check" => "text.links"}, nil)
      ["step/text.links"]
  """
  @spec asked_in(map(), String.t() | nil) :: [String.t()]
  def asked_in(%{"asked_in" => [_one | _more] = entries}, _words), do: entries

  def asked_in(%{"check" => check, "pack" => "" <> pack}, _words),
    do: [pack, entry(pack, check)]

  def asked_in(%{"check" => check}, nil), do: [entry(@own, check)]

  def asked_in(%{"check" => check}, words) do
    hash = :crypto.hash(:sha256, words) |> Base.encode16(case: :lower) |> binary_part(0, 12)
    [entry(@own, check) <> "/" <> hash]
  end

  @doc "The entry among what `asked_in/2` gave that an address names first."
  @spec first_entry([String.t()]) :: String.t() | nil
  def first_entry(asked_in), do: Enum.find(asked_in, &String.contains?(&1, "/"))

  @doc """
  The rows that were asked for `key`, a pack's key or an entry: a filter on `asked_in`, which the
  findings have an index for.
  """
  @spec asked_for(String.t()) :: Ash.Expr.t()
  def asked_for(key), do: expr(fragment("? @> ?::text[]", asked_in, ^[key]))

  @doc """
  The keys of the checks of code that the packs of `checks` ask for, each once
  (`MishkaAutomation.Coding.Check`). One query when a line names a pack.
  """
  @spec placed([map()], String.t()) :: [String.t()]
  def placed(checks, site_id) do
    packs = if keys(checks) == [], do: %{}, else: checks |> keys() |> fetch(site_id)

    for line <- checks,
        {key, profile} <- List.wrap(named(line)),
        %{off: nil} = pack <- List.wrap(packs[key]),
        %{runs: :place} = check <- pack.checks,
        on?(check, profile),
        uniq: true,
        do: check.check
  end

  @doc "Whether `pack` holds checks of code, which only a step with a place for them can use."
  @spec of_code?(t()) :: boolean()
  def of_code?(pack), do: Enum.any?(pack.checks, &(&1.runs == :place))

  ## Who uses them

  @doc """
  How many workflows of `site_id`, or of every site (nil), that are not archived use each pack of `keys`,
  live or in their draft: one query.
  """
  @spec used([String.t()], String.t() | nil) :: %{String.t() => non_neg_integer()}
  def used([], _site_id), do: %{}

  def used(keys, site_id) do
    aggregates =
      for {key, index} <- Enum.with_index(keys),
          do: {Reads.key(:pack, index), :count, query: using(Workflow, key)}

    {workflows, opts} = Reads.system(Workflow, site_id, :read_any)

    counts =
      workflows |> Ash.Query.filter(is_nil(archived_at)) |> Ash.aggregate!(aggregates, opts)

    for {key, index} <- Enum.with_index(keys),
        into: %{},
        do: {key, counts[Reads.key(:pack, index)] || 0}
  end

  # The workflows of `query` that use the pack `key`, live or in their draft.
  defp using(query, key) do
    has = JSON.encode!(%{steps: [%{checks: [%{check: key(key)}]}]})

    Ash.Query.filter(
      query,
      fragment("? @> (?::text)::jsonb", draft, ^has) or
        fragment("? @> (?::text)::jsonb", live_version.definition, ^has)
    )
  end

  @typedoc "A workflow that uses a pack: each step that does, with its profile, and whether only its draft does."
  @type user :: %{
          id: String.t(),
          name: String.t(),
          steps: [%{name: String.t(), profile: atom()}],
          draft?: boolean()
        }

  @doc """
  The first `most` workflows by name that `used/2` counts for the pack `key` and `actor` may read, and
  whether there are more. Two queries: the workflows and their live versions.
  """
  @spec users(String.t(), map(), String.t(), pos_integer()) :: %{rows: [user()], more?: boolean()}
  def users(key, actor, site_id, most) do
    action = if Scope.master?(actor), do: :read_any, else: :read

    {rows, more} =
      Workflow
      |> Ash.Query.for_read(action, %{}, Scope.opts(actor, site_id))
      |> Ash.Query.filter(site_id == ^site_id and is_nil(archived_at))
      |> using(key)
      |> Ash.Query.select([:id, :name, :draft])
      |> Ash.Query.load(live_version: [:definition])
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.Query.limit(most + 1)
      |> Ash.read!()
      |> Enum.split(most)

    %{rows: Enum.map(rows, &user(&1, key)), more?: more != []}
  end

  defp user(%{id: id, name: name, draft: draft, live_version: live}, key) do
    case steps(live && live.definition, key) do
      [] -> %{id: id, name: name, steps: steps(draft, key), draft?: true}
      steps -> %{id: id, name: name, steps: steps, draft?: false}
    end
  end

  defp steps(%{"steps" => steps}, key) when is_list(steps) do
    for %{"checks" => checks} = step <- steps,
        line <- List.wrap(checks),
        {^key, profile} <- [named(line)],
        do: %{name: step["name"] || step["id"], profile: Profile.named(profile)}
  end

  defp steps(_none, _key), do: []

  @doc """
  The packs offered to the workflow `workflow_id` of `site_id`: a pack a site made may be for some
  projects only. One query, and one for the workflow's project when a pack asks for it.
  """
  @spec offered(String.t(), String.t()) :: [t()]
  def offered(site_id, workflow_id) do
    packs = all(site_id)

    case Enum.any?(packs, &(&1.projects != [])) do
      false ->
        packs

      true ->
        project_id = project_id(workflow_id, site_id)
        Enum.filter(packs, &(&1.projects == [] or project_id in &1.projects))
    end
  end

  defp project_id(workflow_id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:project_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> then(&(&1 && &1.project_id))
  end
end
