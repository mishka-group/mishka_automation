# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Limits do
  @moduledoc """
  How much words from outside may start in a day (#392, ADR 0110), so nobody spends a site's model calls by sending much.
  Every start of a trigger whose words come from outside (`MishkaAutomation.Guard.Words`) is asked here first, before a run and
  before any model: a webhook's call, a form, a visitor's comment, kept or in memory. Staff, a schedule, a signal of the
  site and a run's own change are not asked. What a limit takes away is the start, never the mark.

  ## The numbers

  Each is a setting of the door and, where that is empty, of the site (`MishkaAutomation.Triggers.Defaults`); 0 is no limit:

  | Name | Shipped | Holds |
  |---|---|---|
  | `writer_day` | 20 | messages of one writer a day |
  | `known_day` | 200 | messages a day of a writer the site knows (`MishkaAutomation.Guard.Known`) |
  | `door_day` | 1,000 | messages of the door a day, whoever writes |
  | `letters` | 50,000 | letters of one message |
  | `same_text` | 3 | times one writer's same text is taken in a day |
  | `new_account_days` | 0 | days since the address of an account was confirmed, where somebody is signed in; one with no such day is new |
  | `money_day` | 0 | US dollars the runs of the door spend on models in a day |

  A webhook that checks a signature is called by one system its site set up, and a trusted one too: of the site's
  values only the writer's hold for it, the others when its own form says them.

  ## Who wrote it

  A signed-in visitor by their account. At a webhook whoever the field named in its own `writer_in` holds (`sender.login`), which
  a signed call alone proves: without a signature it can only narrow, and nobody is known by it. A form sent by somebody
  not signed in has no writer, so only the door's numbers hold it. Kept is a hash made for the site (`writer/2`).

  ## Over a limit

    * `{:limited, sentence, seconds}`: it starts nothing and comes again after so many seconds. A writer over their own number, a
      message too long, the same text again. It uses none of the door's number and opens no card, so a stranger opens none.
    * `{:held, held}`: its run is made and waits (`held_for: :guard`, `MishkaAutomation.Guard.Held`), for the next day or a
      person. The door's number, its money, a new account, or a check of a plugin. A door holds as many as one more day's
      number, then it is `:limited` too.

  Where nothing can wait, nothing is held and it is `:limited`: a run in memory, an event that is gathered (`waits: false`),
  a trigger that answers its caller. What the caller reads is fixed, and says nothing of a check or of who is known.

  A chat hands its writer and its room to `MishkaAutomation.Guard.Counts.up/2` itself.

  ## A check of your own

  A plugin of `"automation:guard:check"` (`MishkaAutomation.Events.guard_check/0`) looks at each message the free checks let
  through, and can only hold it. One that raises, or answers anything else, holds it too.

      def call(%{input: %{"body" => body}} = data) do
        if MyExtension.spam?(body),
          do: {:reply, %{data | decision: {:hold, "It looks like spam."}}},
          else: {:reply, data}
      end

  It is handed `site_id`, `workflow_id`, `trigger_id`, `door` (the trigger's type), `input`, `decision: :go` and `writer`: nil for
  nobody, else their hash (`id`), whether they are `known`, and `age_days`, how old their account is, where the door knows
  it. It runs while the sender waits, so slow work is not for it.

  ## Queries

  None for a message within the limits but the first of the day to a door on a server
  (`MishkaAutomation.Guard.Counts`).

  ## Telemetry

    * `[:mishka_cms, :automation_guard, :limited]` (`limited_event/0`) for each message over a limit, with the metadata `:site_id`,
      `:workflow_id`, `:trigger_id`, `:door`, `:why` (`:writer`, `:letters`, `:same_text`, `:door`, `:money`, `:new_account`,
      `:check`) and `:held` (whether its run waits).
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.Guard.{Counts, Known, Trusted, Words}
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Triggers.Defaults

  @limited [:mishka_cms, :automation_guard, :limited]
  @names ~w(writer_day known_day door_day letters same_text new_account_days money_day)
  @of_open_doors ~w(door_day letters same_text)
  @dollar 1_000_000

  @typedoc "Why a message is over a limit."
  @type why :: :writer | :letters | :same_text | :door | :money | :new_account | :check

  @typedoc "What a held run keeps: why, the sentence, when it may begin by itself (nil: when a person says so) and its writer."
  @type held :: %{
          why: why(),
          said: String.t(),
          until: DateTime.t() | nil,
          writer: String.t() | nil
        }

  @doc "The telemetry event of a message over a limit, see the moduledoc."
  @spec limited_event() :: [atom()]
  def limited_event, do: @limited

  @doc "The names of the numbers, see the moduledoc."
  @spec names() :: [String.t()]
  def names, do: @names

  @doc "What holds the door `trigger`, by name: its own numbers, else its site's, and its `writer_in`."
  @spec of(map()) :: %{String.t() => term()}
  def of(%{site_id: site_id} = trigger) do
    own = Map.get(trigger, :limits) || %{}
    spared = if checked?(trigger), do: @of_open_doors, else: []

    @names
    |> Map.new(&{&1, number(own[&1], &1, &1 in spared, site_id)})
    |> Map.put("writer_in", own["writer_in"])
  end

  defp number(nil, _name, true, _site_id), do: 0
  defp number(nil, name, false, site_id), do: Defaults.get(name, site_id)
  defp number(own, _name, _spared, _site_id), do: own

  @doc "Whether `trigger` is a door whose caller is proved: a webhook that checks a signature, or one the site trusts."
  @spec checked?(map()) :: boolean()
  def checked?(trigger), do: is_binary(Trusted.name(trigger)) or Trusted.may(trigger) == :ok

  @doc """
  The hash a writer is counted and kept under: the same for one writer of the site `site_id`, whatever its case, and another on
  each site. nil for nobody.
  """
  @spec writer(String.t(), term()) :: String.t() | nil
  def writer(site_id, name) when is_binary(name) do
    case name |> String.trim() |> String.downcase() do
      "" -> nil
      name -> hashed(site_id, name)
    end
  end

  def writer(site_id, name) when is_integer(name), do: hashed(site_id, to_string(name))
  def writer(_site_id, _nobody), do: nil

  defp hashed(site_id, name) do
    :hmac
    |> :crypto.mac(:sha256, secret(site_id), name)
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end

  defp secret(site_id) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)

    :crypto.mac(
      :hmac,
      :sha256,
      endpoint.config(:secret_key_base),
      "automation:guard:writer:" <> site_id
    )
  end

  @doc """
  The signed-in visitor who did something, as the door of a CMS event hands them over: their hash and since when their account
  is, which the CMS keeps as the day its address was confirmed. nil for nobody.
  """
  @spec visitor(String.t() | nil, map() | nil) :: map() | nil
  def visitor(site_id, %{actor: %{id: id} = person}) when is_binary(site_id) and is_binary(id) do
    since = with %DateTime{} = at <- Map.get(person, :confirmed_at), do: DateTime.to_iso8601(at)
    %{"hash" => writer(site_id, id), "since" => since}
  end

  def visitor(_site_id, _nobody), do: nil

  @doc """
  Whether the message `given` (a fire's or a memory fire's arguments) may start a run of `trigger` now, counted in: see "Over a
  limit".
  """
  @spec asked(map(), map()) :: :ok | {:limited, String.t(), pos_integer()} | {:held, held()}
  def asked(%{on: false}, _given), do: :ok
  def asked(%{removed_at: %DateTime{}}, _given), do: :ok

  def asked(trigger, given) do
    case Switch.on?(trigger.site_id) and from_outside?(trigger, given) do
      true ->
        trigger
        |> of()
        |> passed(trigger, given[:payload] || %{}, given[:writer], given[:waits] != false)

      false ->
        :ok
    end
  end

  defp from_outside?(_trigger, %{sandbox: true}), do: false
  defp from_outside?(_trigger, %{counted: true}), do: false
  defp from_outside?(_trigger, %{origin: origin}) when not is_nil(origin), do: false

  defp from_outside?(trigger, given) do
    trigger.type
    |> Fire.type()
    |> Words.of_start(
      trigger.type,
      trigger.settings,
      given[:payload] || %{},
      Words.from(given[:touched])
    )
    |> Kernel.!=([])
  end

  defp passed(limits, trigger, payload, visitor, waits?) do
    writer = who(limits, trigger, payload, visitor)
    known? = known?(trigger, writer, visitor)

    message = %{
      trigger: trigger,
      payload: payload,
      writer: writer,
      known?: known?,
      since: visitor["since"],
      signed_in?: is_map(visitor),
      waits?: waits? and trigger.settings["respond"] != "output"
    }

    with :ok <- short(limits, message),
         :ok <- writer_has_room(limits, message),
         :ok <- new_text(limits, message),
         do: held(limits, message)
  end

  defp who(_limits, _trigger, _payload, %{"hash" => hash}), do: hash

  defp who(%{"writer_in" => "" <> path}, trigger, payload, _nobody),
    do: writer(trigger.site_id, get(payload, String.split(path, ".")))

  defp who(_limits, _trigger, _payload, _nobody), do: nil

  defp get(value, []), do: value
  defp get(%{} = map, [name | rest]), do: map |> Map.get(name) |> get(rest)
  defp get(_value, _path), do: nil

  # A caller that proves nothing makes nobody known.
  defp known?(_trigger, nil, _visitor), do: false

  defp known?(trigger, writer, visitor),
    do:
      (is_map(visitor) or checked?(trigger)) and Known.known?(trigger.site_id, trigger.id, writer)

  ## The free checks

  defp short(%{"letters" => most}, message) do
    case most == 0 or letters(message.payload) <= most do
      true ->
        :ok

      false ->
        limited(
          message,
          :letters,
          plain("default", gettext_noop("It is too long: {$count} letters at most."), count: most)
        )
    end
  end

  defp writer_has_room(_limits, %{writer: nil}), do: :ok

  defp writer_has_room(limits, message) do
    most = if message.known?, do: limits["known_day"], else: limits["writer_day"]

    case Counts.up(of_writer(message), most) do
      {:ok, _count} ->
        :ok

      :over ->
        limited(
          message,
          :writer,
          gettext("You sent as many messages as are taken in a day. Try again tomorrow.")
        )
    end
  end

  defp new_text(_limits, %{writer: nil}), do: :ok

  defp new_text(%{"same_text" => most}, message) do
    with text when is_binary(text) <- said(message.payload),
         false <- Counts.few?(counted(message, "#{message.writer}:#{text}"), most) do
      :ok = message |> of_writer() |> Counts.back()
      limited(message, :same_text, gettext("The same text came before, so it started nothing."))
    else
      _new -> :ok
    end
  end

  defp of_writer(%{writer: writer} = message), do: counted(message, writer)
  defp counted(%{trigger: trigger}, name), do: {trigger.site_id, trigger.id, name}

  @doc """
  How many letters the texts of `payload` hold together: what somebody wrote, not its ids and addresses, which have no space.

      iex> MishkaAutomation.Guard.Limits.letters(%{"id" => "a-long-id", "values" => [%{"body" => "Hi all"}, "Me too"]})
      12
  """
  @spec letters(term()) :: non_neg_integer()
  def letters(payload), do: payload |> texts() |> Enum.sum_by(&String.length/1)

  # A hash of everything somebody wrote in it, nil when that is nothing.
  defp said(payload) do
    case texts(payload) do
      [] ->
        nil

      texts ->
        texts
        |> Enum.sort()
        |> :erlang.term_to_binary()
        |> then(&:crypto.hash(:sha256, &1))
        |> Base.url_encode64()
    end
  end

  defp texts(%_struct{}), do: []
  defp texts(%{} = map), do: map |> Map.values() |> texts()
  defp texts(list) when is_list(list), do: Enum.flat_map(list, &texts/1)

  defp texts(text) when is_binary(text),
    do: if(String.contains?(text, [" ", "\n", "\t"]), do: [text], else: [])

  defp texts(_value), do: []

  ## What is held

  defp held(limits, message) do
    with :ok <- money_left(limits, message),
         :ok <- old_enough(limits, message),
         :ok <- door_has_room(limits, message) do
      plugins(limits, message)
    end
  end

  defp money_left(%{"money_day" => most} = limits, message) do
    case most > 0 and Counts.total(counted(message, "money")) >= round(most * @dollar) do
      true ->
        wait(
          limits,
          message,
          :money,
          gettext("The money this door may spend on models today is used up."),
          tomorrow(message)
        )

      false ->
        :ok
    end
  end

  defp old_enough(%{"new_account_days" => days} = limits, message) do
    case message.signed_in? and days > 0 and not message.known? and
           young?(age_days(message.since), days) do
      true ->
        wait(
          limits,
          message,
          :new_account,
          gettext("It came from a new account, so a person looks at it first."),
          nil
        )

      false ->
        :ok
    end
  end

  defp young?(nil, _days), do: true
  defp young?(age, days), do: age < days

  defp age_days("" <> since) do
    case DateTime.from_iso8601(since) do
      {:ok, at, _offset} -> DateTime.diff(DateTime.utc_now(), at, :day)
      _unknown -> nil
    end
  end

  defp age_days(_unknown), do: nil

  defp door_has_room(%{"door_day" => most} = limits, message) do
    case Counts.up(counted(message, "all"), most) do
      {:ok, _count} ->
        :ok

      :over ->
        said =
          plain(
            "default",
            gettext_noop("More than {$count} messages came through this door today."),
            count: most
          )

        wait(limits, message, :door, said, tomorrow(message))
    end
  end

  defp plugins(limits, %{trigger: trigger} = message) do
    data = %{
      site_id: trigger.site_id,
      workflow_id: trigger.workflow_id,
      trigger_id: trigger.id,
      door: trigger.type,
      writer: shown(message),
      input: message.payload,
      decision: :go
    }

    case Hooks.call(Events.guard_check(), data, trigger.site_id) do
      %{decision: :go} ->
        :ok

      %{decision: {:hold, "" <> said}} when said != "" ->
        checked(limits, message, String.slice(said, 0, 500))

      _failed ->
        checked(
          limits,
          message,
          gettext("A check of it could not run, so a person looks at it first.")
        )
    end
  end

  defp shown(%{writer: nil}), do: nil

  defp shown(message),
    do: %{id: message.writer, known: message.known?, age_days: age_days(message.since)}

  defp checked(limits, message, said) do
    :ok = message |> counted("all") |> Counts.back()
    wait(limits, message, :check, said, nil)
  end

  # A door holds as many as one more day's number.
  defp wait(_limits, %{waits?: false} = message, why, _said, _until),
    do: limited(message, why, gettext("No more messages are taken now. Try again tomorrow."))

  defp wait(limits, message, why, said, until) do
    case Counts.up(counted(message, "held"), most_held(limits)) do
      {:ok, _count} ->
        told(message, why, true)
        {:held, %{why: why, said: said, until: until, writer: message.writer}}

      :over ->
        limited(message, why, gettext("No more messages are taken now. Try again tomorrow."))
    end
  end

  defp most_held(%{"door_day" => 0}), do: Defaults.shipped()["door_day"]
  defp most_held(%{"door_day" => most}), do: most

  defp limited(message, why, said) do
    told(message, why, false)
    {:limited, said, max(DateTime.diff(tomorrow(message), DateTime.utc_now()), 1)}
  end

  defp tomorrow(%{trigger: %{site_id: site_id}}), do: next_day(site_id)

  @doc "When the next day of the site `site_id` begins."
  @spec next_day(String.t()) :: DateTime.t()
  def next_day(site_id), do: SiteClock.day_start(site_id, DateTime.utc_now(), 1)

  defp told(%{trigger: trigger}, why, held?) do
    :telemetry.execute(@limited, %{count: 1}, %{
      site_id: trigger.site_id,
      workflow_id: trigger.workflow_id,
      trigger_id: trigger.id,
      door: trigger.type,
      why: why,
      held: held?
    })
  end

  ## Its money, and what goes on

  @doc "Counts what a model call of a run of the door `trigger_id` cost, in US dollars."
  @spec spent(String.t(), String.t() | nil, Decimal.t()) :: :ok
  def spent(_site_id, nil, _cost), do: :ok

  def spent(site_id, trigger_id, cost) do
    amount = cost |> Decimal.mult(@dollar) |> Decimal.round(0, :up) |> Decimal.to_integer()
    Counts.add({site_id, trigger_id, "money"}, amount)
  end

  @doc "`count` held messages of the door begin, as a new day came: they count in its number."
  @spec begun(String.t(), String.t(), non_neg_integer()) :: :ok
  def begun(site_id, trigger_id, count), do: Counts.add({site_id, trigger_id, "all"}, count)
end
