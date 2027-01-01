# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Wakes do
  @moduledoc """
  A bot wakes for an item of its mailbox, and what comes of it (#59).

  ## Beginning

  `begin/1` runs in the item's own job. It locks the bot, so two items never count the same wake, and
  then:

    * a bot that is paused or archived, or whose team a person holds, starts nothing: the item waits;
    * an item of a chat ends with one fixed sentence and no model call when a cap is met (`limit`): the
      answers of a day to one guest or in one room, the bot's wakes of the day, or its runs at once;
    * what nobody wrote waits for the end of its team's quiet hours (`MishkaAutomation.Bots.Quiet`);
    * one that used its `wakes_a_day` (a day of the site's time zone) puts the item off to the next
      day, and its owner is told, once a day;
    * else a run of the bot's workflow starts under its account, with why (`reason/1`). A bot that is
      busy has the run wait its turn (`at_once`, `MishkaAutomation.Resources.Changes.StartRun`). A run
      that waits, for a person or anything else, does not make it busy; answered while the bot is
      full, it goes on in its turn (`MishkaAutomation.Resources.Changes.WakeInTurn`). What was
      written without "Wake it now" is taken along: each such item gets its own wake.

  A start that a spent budget refuses loses nothing: the item waits (`put_off_by: :budget`), and `room/0`
  lets it begin once its budgets have room again. Any other refusal (Automation is off on the site)
  ends the item with that sentence.

  ## Ending

  `settle/1` ends the item as its run did: the answer with the notes it came from
  (`MishkaAutomation.Bots.Sources`), or why there is none. Whoever wrote it is told in their bell
  (`automation:bot:answered`), with no word of the answer in the notice. An answer that asks first
  waits as a draft until a person sends it. A wake that hands parts on ends no item: it wakes again with what came
  back (`MishkaAutomation.Bots.Handoffs`). An answer to a chat goes back to it when the chat's rules let it go by
  itself, and waits as a draft with the reason when they do not (`MishkaAutomation.Bots.Chat`).

  ## Telemetry

    * `[:mishka_cms, :automation_bot, :woke]` with `:site_id`, `:bot_id`, `:item_id` and `:run_id`;
    * `[:mishka_cms, :automation_bot, :capped]` when an item is put off to the next day, waits for a
      budget, or meets a cap of a chat (`:why`: `:day`, `:budget`, `:guest`, `:room`, `:busy`);
    * `[:mishka_cms, :automation_bot, :answered]` with `%{duration: milliseconds}` and the item's
      `:state`. Never what was asked or answered.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias Ash.Error.Changes.StaleRecord
  alias MishkaAutomation.{Bot, BotItem, People, Run, Spend, StepRun}

  alias MishkaAutomation.Bots.{
    Body,
    Chat,
    Earlier,
    Handoffs,
    Mail,
    Quiet,
    Rules,
    Signals,
    Sources,
    Teams,
    Tools
  }

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.Subject
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Notify

  require Ash.Query

  @woke [:mishka_cms, :automation_bot, :woke]
  @capped [:mishka_cms, :automation_bot, :capped]
  @answered [:mishka_cms, :automation_bot, :answered]
  @ended [:succeeded, :failed, :cancelled, :skipped]
  @reason_letters 120

  @doc "The telemetry events: a wake, a wake put off to the next day, an item that ended."
  @spec events() :: [[atom()]]
  def events, do: [@woke, @capped, @answered]

  ## Beginning

  @doc "Wakes the bot of `item` for it, when it may; answers the item as it stands then."
  @spec begin(BotItem.t()) :: {:ok, BotItem.t()} | {:error, term()}
  def begin(item) do
    [Bot, BotItem, Run]
    |> Ash.transact(fn -> taken(item) end)
    |> begun(item)
  end

  defp taken(item) do
    bot = locked(item)

    case item |> Ash.reload!(authorize?: false, tenant: item.site_id) |> stands(bot) do
      :go -> woken(item, bot)
      other -> other
    end
  end

  @doc "The bot that `item`, or anything else of a bot, names, locked until the transaction ends, so nothing begins for it meanwhile."
  @spec locked(%{optional(atom()) => term(), bot_id: String.t(), site_id: String.t()}) :: Bot.t()
  def locked(item) do
    Bot
    |> Ash.Query.filter(id == ^item.bot_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(tenant: item.site_id, authorize?: false)
  end

  defp stands(%{state: :waiting} = item, %{paused_at: nil, archived_at: nil} = bot) do
    case Teams.get(bot.team_id, bot.site_id, [:held]) do
      %{held: true} -> {:waits, item}
      team -> stands(item, bot, quiet(team, item))
    end
  end

  defp stands(item, _bot), do: {:waits, item}

  defp stands(item, _bot, %DateTime{} = until) do
    with {:ok, item} <- write(item, :put_off, %{not_before: until, put_off_by: :quiet}),
         do: {:waits, item}
  end

  defp stands(item, bot, nil) do
    cond do
      limit = chat?(item) && met(item, bot) -> limited(item, limit)
      woke_today(bot) < bot.wakes_a_day -> :go
      true -> put_off(item, bot)
    end
  end

  # What nobody wrote waits for the end of its team's quiet hours.
  defp quiet(%{quiet: quiet}, %{from_id: nil, guest: nil, room: nil, parent_id: nil} = item)
       when quiet != :none,
       do: Quiet.until(quiet, DateTime.utc_now(), SiteClock.zone(item.site_id))

  defp quiet(_team, _item), do: nil

  # A part, and an item that wakes again with what came back, belong to an answer the chat waits for already.
  defp chat?(%{parent_id: nil, wakes: 0} = item),
    do: is_binary(item.room) or is_binary(item.guest)

  defp chat?(_item), do: false

  # The cap an item of a chat meets: a chat is answered now or never, so it does not wait for a day.
  defp met(item, bot) do
    today = today(bot.site_id)

    cond do
      is_binary(item.guest) and answers(bot, today, guest: item.guest) >= bot.guest_a_day ->
        :guest

      is_binary(item.room) and answers(bot, today, room: item.room) >= bot.room_a_day ->
        :room

      woke_today(bot) >= bot.wakes_a_day ->
        :day

      at_work(bot) >= bot.at_once ->
        :busy

      true ->
        nil
    end
  end

  defp answers(bot, since, of) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and taken_at >= ^since)
    |> Ash.Query.filter(^of)
    |> Ash.count!(tenant: bot.site_id, authorize?: false)
  end

  # A wake that waits for a person takes no place; one that was answered and waits its turn does.
  defp at_work(bot) do
    BotItem
    |> Ash.Query.filter(
      bot_id == ^bot.id and state == :taken and
        exists(run, takes_slot or waits_turn or state == :held)
    )
    |> Ash.count!(tenant: bot.site_id, authorize?: false)
  end

  defp limited(item, limit) do
    with {:ok, item} <-
           write(item, :finish, %{state: :failed, limit: limit, note: Mail.limit_said(limit)}),
         do: {:limited, item}
  end

  @doc "How many times `bot` woke today, a day of its site's time zone. One query."
  @spec woke_today(Bot.t()) :: non_neg_integer()
  def woke_today(bot) do
    since = today(bot.site_id)

    Run
    |> Ash.Query.filter(workflow.bot_id == ^bot.id and inserted_at >= ^since)
    |> Ash.count!(tenant: bot.site_id, authorize?: false)
  end

  @doc "When today began on `site_id`, in its time zone; the next day with `days: 1`."
  @spec today(String.t(), integer()) :: DateTime.t()
  def today(site_id, days \\ 0),
    do: SiteClock.day_start(site_id, DateTime.utc_now(), days)

  defp put_off(item, bot) do
    until = today(bot.site_id, 1)

    first? =
      BotItem
      |> Ash.Query.filter(bot_id == ^bot.id and not_before >= ^until)
      |> Ash.exists?(tenant: bot.site_id, authorize?: false)
      |> Kernel.not()

    with {:ok, item} <- write(item, :put_off, %{not_before: until, put_off_by: :wakes}),
         do: {:capped, item, bot, first?}
  end

  defp woken(item, bot) do
    account = account(bot)

    with {:ok, run} <- run(item, bot, account),
         own = bot |> Body.offered() |> Enum.map(& &1.name) |> Tools.permissions(),
         {:ok, item} <-
           write(item, :taken, %{run_id: run.id, needs: Handoffs.needs(item, own)}) do
      {:woke, item, bot}
    end
  end

  defp account(bot) do
    {:ok, account} = Actor.lookup(%{"id" => bot.account_id})
    account
  end

  defp run(item, bot, account) do
    item = Ash.load!(item, [from: [:id, :email, :name, :site_id]], authorize?: false)

    Run
    |> Changeset.for_create(
      :wake_bot,
      %{
        workflow_id: Body.of(bot).id,
        started_by_label: bot.name,
        reason: reason(item),
        input: %{
          "item" => item.id,
          "rules" => Rules.told(bot),
          "before" => Earlier.told(item),
          "from" => writer(item),
          "what" => what(item),
          "text" => item.text,
          "parts" => Handoffs.came(item),
          "team" => Handoffs.told(bot, item)
        }
      },
      actor: account,
      tenant: bot.site_id,
      authorize?: false
    )
    # A chain of workflows and teams that start each other ends where the site says.
    |> Changeset.force_change_attribute(:signal_depth, item.chain)
    |> Changeset.force_change_attribute(:data, Words.begun(%{}, touched(item)))
    |> Ash.create()
  end

  # The marks of what it wakes for, so the floor of the guard holds its run as any other
  # (`MishkaAutomation.Guard.Floor`).
  defp touched(item) do
    for {true, mark} <- [
          {chat_asked?(item), Words.mark("chat")},
          {item.outside, Words.mark(door(item))},
          {item.read_outside, Words.mark("ai.agent", nil, Body.step_id())}
        ],
        do: mark
  end

  defp chat_asked?(item), do: is_binary(item.room) or is_binary(item.guest)

  defp door(item), do: if(Signals.named(item), do: "signal", else: "team.give")

  defp writer(%{for_run_id: id, parent_id: nil} = item) when is_binary(id), do: workflow(item)
  defp writer(%{kind: :handoff} = item), do: item |> hander() |> Map.fetch!(:name)

  defp writer(%{from_id: nil, guest_name: name}) when is_binary(name) and name != "",
    do: gettext("{$name}, a guest", name: name)

  defp writer(%{from_id: nil, guest: guest}) when is_binary(guest), do: gettext("A guest")

  defp writer(%{from_id: nil} = item) do
    case Signals.named(item) do
      nil -> gettext("The site")
      name -> gettext("The signal {$name}", name: name)
    end
  end

  # A master's name is never told to a site, and the run is the site's.
  defp writer(%{from: %{site_id: site_id} = person}) when is_binary(site_id),
    do: People.kept(person)

  defp writer(_master), do: People.a_master()

  defp workflow(%{for_run_id: id, site_id: site_id}) do
    %{workflow: %{name: name}} =
      Ash.get!(Run, id,
        action: :engine_read,
        load: [workflow: [:name]],
        tenant: site_id,
        authorize?: false
      )

    gettext("The workflow \"{$name}\"", name: name)
  end

  defp hander(%{through: through, site_id: site_id}),
    do: Ash.get!(Bot, List.last(through), tenant: site_id, authorize?: false)

  defp what(%{times: times} = item) when times > 1,
    do: "#{what(%{item | times: 1})}, told #{times} times"

  defp what(%{kind: :question}), do: "a question"
  defp what(%{kind: :handoff}), do: "a part of its own work, and it gets your answer back"
  defp what(_item), do: "work to do"

  @doc "Why the bot woke for `item`, as its run keeps it."
  @spec reason(BotItem.t()) :: String.t()
  def reason(item) do
    sentence =
      case item.kind do
        :question -> gettext_noop("{$who} asked it a question")
        :work -> gettext_noop("{$who} gave it work")
        :handoff -> gettext_noop("{$who} handed it a part")
      end

    "default" |> plain(sentence, who: writer(item)) |> String.slice(0, @reason_letters)
  end

  defp begun({:ok, {:woke, item, bot}}, _item) do
    told(@woke, item, %{count: 1})
    take_along(bot)
    {:ok, item}
  end

  defp begun({:ok, {:capped, item, bot, first?}}, _item) do
    capped(item, :day)
    if first?, do: tell_owner(bot)
    {:ok, item}
  end

  defp begun({:ok, {:limited, item}}, _item) do
    capped(item, item.limit)
    ended(item)
  end

  defp begun({:ok, {:waits, item}}, _item), do: {:ok, item}

  # The start was refused before it wrote anything: it waits for its budget, or says why.
  defp begun({:error, %{errors: _errors} = error}, item) do
    case spent?(item) do
      true ->
        wait_for_room(item)

      false ->
        finished(item, %{state: :failed, note: Raised.refusal(error, "the start of a bot's run")})
    end
  end

  defp begun({:error, error}, _item), do: {:error, error}

  defp wait_for_room(item) do
    case write(item, :put_off, %{put_off_by: :budget}) do
      {:ok, item} ->
        capped(item, :budget)
        {:ok, item}

      {:error, %{errors: [%StaleRecord{} | _rest]}} ->
        {:ok, Ash.reload!(item, tenant: item.site_id, authorize?: false)}

      {:error, error} ->
        {:error, error}
    end
  end

  # Whether a budget the bot's calls count against has nothing left, as the engine asks it at a start.
  defp spent?(%{bot_id: bot_id, site_id: site_id}) do
    bot = Ash.get!(Bot, bot_id, tenant: site_id, authorize?: false)
    workflow = Body.of(bot)

    Installed.budget_on?(site_id) and
      site_id
      |> Subject.of(workflow.id)
      |> Map.merge(%{site_id: site_id, workflow_id: workflow.id})
      |> Spend.standing()
      |> Enum.any?(&(Spend.state(&1, &1.spent) == :held))
  end

  @doc """
  Lets the items that waited for a budget begin where it has room again: it was raised, a new day or month
  began, or Budget is off. It runs with `MishkaAutomation.Resources.Actions.ReleaseBudgetHeld`, each
  minute and at once after a budget changed. One query when none waits. Answers how many bots go on.
  """
  @spec room() :: non_neg_integer()
  def room do
    BotItem
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(state == :waiting and put_off_by == :budget)
    |> Ash.Query.distinct([:bot_id])
    |> Ash.read!(page: false)
    |> Enum.reject(&spent?/1)
    |> Enum.map(&Ash.get!(Bot, &1.bot_id, tenant: &1.site_id, authorize?: false))
    |> Enum.map(&again/1)
    |> length()
  end

  # "Off: it reads the message when something else wakes it."
  defp take_along(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state == :waiting and wake == false)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(&write(&1, :wake_now, %{}))
  end

  @doc """
  Lets what waits for `bot` and asks to be read begin now: it is on again, or it may wake more often. What a
  person had come back later stays until then.
  """
  @spec again(Bot.t()) :: :ok
  def again(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state == :waiting and wake == true)
    |> Ash.Query.filter(is_nil(put_off_by) or put_off_by != :person)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(&write(&1, :wake_now, %{}))
  end

  @doc "Ends what waits for `bot`, which was archived, and tells whoever wrote it."
  @spec closed(Bot.t()) :: :ok
  def closed(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state in [:waiting, :parts, :person, :draft])
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(
      &finished(&1, %{
        state: :failed,
        answer: nil,
        sources: [],
        note: said(gettext_noop("The bot was archived."))
      })
    )
  end

  defp tell_owner(%{owner_id: nil}), do: :ok

  defp tell_owner(bot) do
    Notify.deliver(
      %{
        type: "automation:bot:capped",
        title: gettext_noop("A bot used its wakes of today"),
        body:
          plain(
            "default",
            gettext_noop(
              "\"{$bot}\" sleeps until tomorrow. What waits for it stays in its mailbox."
            ),
            bot: bot.name
          ),
        icon: "hero-moon",
        severity: :warn,
        link: Routes.bot_path(bot.id),
        source: "mishka_automation",
        metadata: %{"bot_id" => bot.id}
      },
      user: bot.owner_id,
      site_id: bot.site_id
    )
  end

  ## Ending

  @doc "Ends `item` as its run ended; one whose run still goes stays as it is."
  @spec settle(BotItem.t()) :: {:ok, BotItem.t()} | {:error, term()}
  def settle(item) do
    run =
      Ash.get!(Run, item.run_id,
        action: :engine_read,
        tenant: item.site_id,
        authorize?: false,
        load: [:cost]
      )

    case run.state in @ended do
      true ->
        item |> heard(run) |> came(run |> how() |> Map.put(:cost, sum(item.cost, run.cost)))

      false ->
        {:ok, item}
    end
  end

  # What its wake read from outside beside what it woke for stays with it, and with what it is a part of.
  defp heard(%{read_outside: true} = item, _run), do: item

  defp heard(item, %{data: data}) do
    case Words.everything(data) -- (get_in(data, ["touched", "input"]) || []) do
      [] ->
        item

      _more ->
        ids = Enum.reject([item.id, item.parent_id], &is_nil/1)

        BotItem
        |> Ash.Query.filter(id in ^ids)
        |> Ash.bulk_update!(:heard_outside, %{}, tenant: item.site_id, authorize?: false)

        %{item | read_outside: true}
    end
  end

  # What it hands on comes back to it before it answers (`MishkaAutomation.Bots.Handoffs`).
  defp came(item, %{hand_on: lines} = ended) do
    ended = Map.delete(ended, :hand_on)

    case Handoffs.hand_on(item, lines, ended.cost) do
      :none -> came(item, ended)
      handed -> handed
    end
  end

  defp came(item, %{notes: named} = ended) do
    sources = Handoffs.sources(item, named)
    ended = ended |> Map.delete(:notes) |> Map.update!(:sources, &with_parts(&1, sources))
    came(item, ended)
  end

  # An answer the bot may not send by itself waits for a person (`MishkaAutomation.Bots.Mail.ready/1`).
  defp came(%{asks_first: true} = item, %{state: :answered} = ended), do: draft(item, ended)

  # A chat's own rules say how it goes out there.
  defp came(%{event_key: key} = item, %{state: :answered} = ended) when is_binary(key) do
    case Chat.way(item, ended.answer) do
      :alone -> finished(item, Map.put(ended, :alone?, true))
      {:ask, why} -> draft(item, Map.put(ended, :note, why))
      {:never, why} -> finished(item, Map.put(ended, :note, why))
    end
  end

  defp came(item, ended), do: finished(item, ended)

  defp draft(item, ended) do
    case write(item, :ready, Map.delete(ended, :state)) do
      {:ok, item} ->
        Mail.ready(item)
        {:ok, item}

      {:error, %{errors: [%StaleRecord{} | _rest]}} ->
        {:ok, Ash.reload!(item, tenant: item.site_id, authorize?: false)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp with_parts(own, sources), do: Enum.uniq_by(own ++ sources, & &1["address"])

  @doc "What an item cost before, and what its wake cost now; nil when neither is known."
  @spec sum(Decimal.t() | nil, Decimal.t() | nil) :: Decimal.t() | nil
  def sum(nil, now), do: now
  def sum(before, nil), do: before
  def sum(before, now), do: Decimal.add(before, now)

  defp ended(item) do
    duration = DateTime.diff(item.ended_at, item.inserted_at, :millisecond)
    told(@answered, item, %{duration: duration})
    tell_writer(item)
    {:ok, item}
  end

  defp finished(item, ended) do
    case write(item, :finish, ended) do
      {:ok, item} ->
        ended(item)

      # Two signals of one run: the first ended it.
      {:error, %{errors: [%StaleRecord{} | _rest]}} ->
        {:ok, Ash.reload!(item, tenant: item.site_id, authorize?: false)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp how(%{state: :cancelled} = run),
    do: %{state: :failed, note: run.error || said(gettext_noop("A person stopped it."))}

  defp how(run), do: run.data |> get_in(["steps", Body.step_id()]) |> how(run)

  defp how(%{"outcome" => "ok", "output" => %{"answer" => %{"reply" => text} = given}}, run)
       when is_binary(text),
       do: %{
         state: :answered,
         answer: text,
         sources: Sources.of_run(run.id, run.site_id, given["notes"]),
         notes: given["notes"],
         hand_on: given["hand_on"] || []
       }

  defp how(%{"outcome" => "ok", "output" => %{"text" => text}}, _run)
       when is_binary(text) and text != "",
       do: %{state: :answered, answer: text}

  defp how(%{"outcome" => "capped"}, _run),
    do: %{
      state: :failed,
      note: said(gettext_noop("It reached the limit of one run before it had an answer."))
    }

  defp how(%{"output" => %{"why" => why}}, _run) when is_binary(why),
    do: %{state: :failed, note: why}

  defp how(_none, run),
    do: %{state: :failed, note: failed(run) || said(gettext_noop("The model gave no answer."))}

  # The step's own sentence: the run's begins with the name of the step.
  defp failed(run) do
    StepRun
    |> Ash.Query.for_read(:of_run, %{run_id: run.id}, tenant: run.site_id, authorize?: false)
    |> Ash.read!()
    |> Enum.find_value(run.error, & &1.error)
  end

  defp said(sentence), do: plain("default", sentence, [])

  @doc "Tells the person who wrote `item`, in their bell, that it ended."
  @spec tell_writer(BotItem.t()) :: :ok | term()
  def tell_writer(%{from_id: nil}), do: :ok
  # A part goes back to its bot, and the item it belongs to tells whoever wrote.
  def tell_writer(%{parent_id: id}) when is_binary(id), do: :ok
  # What a workflow gave is its step's to hear, and what a chat asked is answered there.
  def tell_writer(%{step_key: key}) when is_binary(key), do: :ok
  def tell_writer(%{event_key: key}) when is_binary(key), do: :ok

  def tell_writer(item) do
    bot = Ash.get!(Bot, item.bot_id, tenant: item.site_id, authorize?: false)
    {title, severity} = notice(item)

    Notify.deliver(
      %{
        type: "automation:bot:answered",
        title: title,
        body: bot.name,
        icon: "hero-chat-bubble-left-right",
        severity: severity,
        link: Routes.bot_path(bot.id, "mail"),
        source: "mishka_automation",
        metadata: %{"bot_id" => bot.id, "item_id" => item.id}
      },
      user: item.from_id,
      site_id: item.site_id
    )
  end

  defp notice(%{state: :answered}), do: {gettext_noop("A bot answered you"), :info}
  defp notice(%{state: :closed}), do: {gettext_noop("A bot's team closed your message"), :info}
  defp notice(_failed), do: {gettext_noop("A bot could not answer you"), :warn}

  defp write(item, action, params) do
    item
    |> Changeset.for_update(action, params, tenant: item.site_id, authorize?: false)
    |> Ash.update()
  end

  defp capped(item, why), do: told(@capped, item, %{count: 1}, %{why: why})

  defp told(event, item, measured, more \\ %{}) do
    :telemetry.execute(
      event,
      measured,
      Map.merge(more, %{
        site_id: item.site_id,
        bot_id: item.bot_id,
        item_id: item.id,
        run_id: item.run_id,
        state: item.state
      })
    )
  end
end
