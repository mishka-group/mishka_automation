# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Wakes do
  @moduledoc """
  A bot wakes for an item of its mailbox, and what comes of it (#59).

  ## Beginning

  `begin/1` runs in the item's own job. It locks the bot, so two items never count the same wake, and
  then:

    * a bot that is paused or archived starts nothing: the item waits;
    * one that used its `wakes_a_day` (a day of the site's time zone) puts the item off to the next
      day, and its owner is told, once a day;
    * else a run of the bot's workflow starts under its account, with why (`reason/1`). A bot that is
      busy has the run wait its turn (`at_once`, `MishkaAutomation.Resources.Changes.StartRun`). What was
      written without "Wake it now" is taken along: each such item gets its own wake.

  A start that is refused (Automation is off on the site, a budget) ends the item with that sentence.

  ## Ending

  `settle/1` ends the item as its run did: the answer with the notes it came from
  (`MishkaAutomation.Bots.Sources`), or why there is none. Whoever wrote it is told in their bell
  (`automation:bot:answered`), with no word of the answer in the notice.

  ## Telemetry

    * `[:mishka_cms, :automation_bot, :woke]` with `:site_id`, `:bot_id`, `:item_id` and `:run_id`;
    * `[:mishka_cms, :automation_bot, :capped]` when an item is put off to the next day;
    * `[:mishka_cms, :automation_bot, :answered]` with `%{duration: milliseconds}` and the item's
      `:state`. Never what was asked or answered.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotItem, People, Run, StepRun}
  alias MishkaAutomation.Bots.{Body, Sources}
  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Spend.AnsweredBy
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

  defp locked(item) do
    Bot
    |> Ash.Query.filter(id == ^item.bot_id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(tenant: item.site_id, authorize?: false)
  end

  defp stands(%{state: :waiting} = item, %{paused_at: nil, archived_at: nil} = bot) do
    case woke_today(bot) < bot.wakes_a_day do
      true -> :go
      false -> put_off(item, bot)
    end
  end

  defp stands(item, _bot), do: {:waits, item}

  @doc "How many times `bot` woke today, a day of its site's time zone. One query."
  @spec woke_today(Bot.t()) :: non_neg_integer()
  def woke_today(bot) do
    since = today(bot.site_id)

    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and taken_at >= ^since)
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

    with {:ok, item} <- write(item, :put_off, %{not_before: until}),
         do: {:capped, item, bot, first?}
  end

  defp woken(item, bot) do
    account = account(bot)

    with {:ok, run} <- run(item, bot, account),
         {:ok, item} <- write(item, :taken, %{run_id: run.id}) do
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
        input: %{"from" => writer(item), "what" => what(item), "text" => item.text}
      },
      actor: account,
      tenant: bot.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  # A master's name is never told to a site, and the run is the site's.
  defp writer(%{from: %{site_id: site_id} = person}) when is_binary(site_id),
    do: People.kept(person)

  defp writer(_master), do: People.a_master()

  defp what(%{kind: :question}), do: "a question"
  defp what(_item), do: "work to do"

  @doc "Why the bot woke for `item`, as its run keeps it."
  @spec reason(BotItem.t()) :: String.t()
  def reason(item) do
    sentence =
      case item.kind do
        :question -> gettext_noop("{$who} asked it a question")
        :work -> gettext_noop("{$who} gave it work")
      end

    "default" |> plain(sentence, who: writer(item)) |> String.slice(0, @reason_letters)
  end

  defp begun({:ok, {:woke, item, bot}}, _item) do
    told(@woke, item, %{count: 1})
    take_along(bot)
    {:ok, item}
  end

  defp begun({:ok, {:capped, item, bot, first?}}, _item) do
    told(@capped, item, %{count: 1})
    if first?, do: tell_owner(bot)
    {:ok, item}
  end

  defp begun({:ok, {:waits, item}}, _item), do: {:ok, item}

  # The start was refused before it wrote anything: the item says why.
  defp begun({:error, %{errors: _errors} = error}, item),
    do: finished(item, %{state: :failed, note: Raised.refusal(error, "the start of a bot's run")})

  defp begun({:error, error}, _item), do: {:error, error}

  # "Off: it reads the message when something else wakes it."
  defp take_along(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state == :waiting and wake == false)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(&write(&1, :wake_now, %{}))
  end

  @doc """
  Lets what waits for `bot` and asks to be read begin now: it is on again, or it may wake more often.
  """
  @spec again(Bot.t()) :: :ok
  def again(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state == :waiting and wake == true)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(&write(&1, :wake_now, %{}))
  end

  @doc "Ends what waits for `bot`, which was archived, and tells whoever wrote it."
  @spec closed(Bot.t()) :: :ok
  def closed(bot) do
    BotItem
    |> Ash.Query.filter(bot_id == ^bot.id and state == :waiting)
    |> Ash.read!(tenant: bot.site_id, authorize?: false)
    |> Enum.each(
      &finished(&1, %{state: :failed, note: said(gettext_noop("The bot was archived."))})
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
        load: [:cost, :model_calls, :unpriced_calls]
      )

    case run.state in @ended do
      true -> finished(item, run |> how() |> Map.merge(spent(run)))
      false -> {:ok, item}
    end
  end

  defp spent(run) do
    turns = AnsweredBy.turns(run, Body.step_id())
    %{cost: run.cost, answered_by: AnsweredBy.of(run, turns, Body.step_id())}
  end

  defp finished(item, ended) do
    case write(item, :finish, ended) do
      {:ok, item} ->
        duration = DateTime.diff(item.ended_at, item.inserted_at, :millisecond)
        told(@answered, item, %{duration: duration})
        tell_writer(item)
        {:ok, item}

      # Two signals of one run: the first ended it.
      {:error, %{errors: [%Ash.Error.Changes.StaleRecord{} | _rest]}} ->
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
         sources: Sources.of_run(run.id, run.site_id, given["notes"])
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

  defp tell_writer(%{from_id: nil}), do: :ok

  defp tell_writer(item) do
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
  defp notice(_failed), do: {gettext_noop("A bot could not answer you"), :warn}

  defp write(item, action, params) do
    item
    |> Changeset.for_update(action, params, tenant: item.site_id, authorize?: false)
    |> Ash.update()
  end

  defp told(event, item, measured) do
    :telemetry.execute(event, measured, %{
      site_id: item.site_id,
      bot_id: item.bot_id,
      item_id: item.id,
      run_id: item.run_id,
      state: item.state
    })
  end
end
