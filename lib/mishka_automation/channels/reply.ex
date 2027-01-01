# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Reply do
  @moduledoc """
  Whether an answer to the chat message that asked goes out by itself (#48, #22, ADR 0090). Everything
  else a chat starts waits for a person (`MishkaAutomation.Trust.Gate.at/3`); an answer in the same room
  and the same thread is what the person came for, so it need not, as long as `way/3` says `:alone`:

    1. the rule `reply` of the account and the room (`MishkaAutomation.Channels.Rules.reply/2`) is "Runs
       alone"; "Asks first" waits, and "Never" sends nothing;
    2. it is text: no button, and no longer than the rule's `letters` or one message of the platform;
    3. a link in it leads to one of the site's own hosts, unless the rule's `links` is `any`;
    4. nothing it was made from is more than whoever asked may read (`MishkaAutomation.Channels.Asker`);
    5. it was made from no other words from outside the site than the message that asked
       (`MishkaAutomation.Guard.Words`), unless a person vouched for them;
    6. the run answered by itself fewer times than the rule's `a_run`;
    7. no plugin on `"automation:channel:reply"` holds it.

  A workflow's answer is the step "Send a message to a channel" with the chat that started the run
  (`of_step/3`), at level 2 or higher. A bot's is asked with `way/3` before it is sent.

  ## A plugin that holds an answer

  It is handed `%{room:, writer:, run_id:, text:, decision: nil}` and puts `{:ask, sentence}` or
  `{:never, sentence}` in `decision`. It can only be stricter than the rules: any other answer changes
  nothing, and a plugin that fails has the answer wait.

      defmodule MyExtension.OfficeHours do
        use MishkaInstaller.Event.Hook, event: "automation:channel:reply"

        @impl true
        def call(data), do: {:reply, %{data | decision: {:ask, "It is after six."}}}
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelRoom, Events, StepRun}
  alias MishkaAutomation.Channels.{Accounts, Asker, Marks, Rules}
  alias MishkaAutomation.Engine.{Hooks, Origin}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.StepType.SendMessage
  alias MishkaAutomation.StepType.SendMessage.Room

  @send "cms.send_message"

  # What a chat makes a link of: an address with a scheme, one that begins with two slashes, and a bare
  # host or number, wherever it stands but in an e-mail address.
  @links [
    ~r|[a-z][a-z0-9+.\-]*://[^\s<>()\[\]"'`]+|iu,
    ~r|(?<![:\w/])//[^\s<>()\[\]"'`]+|u,
    ~r|(?<![\p{L}\p{N}@])(?:[\p{L}\p{N}\-]+\.)+\p{L}{2,}(?::\d+)?(?:[/?#][^\s<>()\[\]"'`]*)?|u,
    ~r|(?<![\p{N}.])\d{1,3}(?:\.\d{1,3}){3}(?![\p{N}.])|u
  ]

  @typedoc "How an answer goes out: nobody is asked, a person is, or nothing is said; with why."
  @type way :: :alone | {:ask, String.t()} | {:never, String.t()}

  @typedoc """
  What asked for the answer: the run, how often it `answered` by itself before, whether it `read_more?`
  than whoever asked may, whether `other_words?` from outside the site are in it than the message that asked, and the
  `writer` a plugin is told of.
  """
  @type asked :: %{
          optional(:run_id) => String.t() | nil,
          optional(:answered) => non_neg_integer(),
          optional(:read_more?) => boolean(),
          optional(:other_words?) => boolean(),
          optional(:writer) => map()
        }

  @doc "Whether a step of this type with these built settings speaks in the chat that started its run."
  @spec answer?(String.t(), term()) :: boolean()
  def answer?(@send, %{channel: channel}), do: channel == Room.here()
  def answer?(_type, _settings), do: false

  @doc """
  How `answer`, a message for `room` (its account loaded), goes out there. No query but for what a plugin
  does.
  """
  @spec way(
          ChannelRoom.t(),
          %{:text => String.t(), optional(:buttons) => list(), optional(atom()) => term()},
          asked()
        ) :: way()
  def way(%{account: account} = room, answer, asked \\ %{}) do
    case Rules.reply(account, room) do
      "never" ->
        {:never, gettext("No answer goes out in this room: its rule says never.")}

      rule ->
        rule
        |> held(answer, asked, {Rules.of(account), room})
        |> stricter(plugged(room, answer, asked))
    end
  end

  defp held("ask", _answer, _asked, _rules),
    do: {:ask, gettext("This answer waits because the room asks first.")}

  defp held(_alone, answer, asked, {rules, %{account: account} = room}) do
    cond do
      match?([_one | _more], answer[:buttons]) ->
        {:ask, gettext("This answer waits because it has buttons.")}

      String.length(answer.text) > min(rules.letters, longest(account)) ->
        {:ask,
         gettext("This answer waits because it is longer than one that goes out by itself.")}

      rules.links == "site" and leaves?(answer.text, room.site_id) ->
        {:ask, gettext("This answer waits because it has a link that leaves the site.")}

      why = made_from(asked) ->
        {:ask, why}

      (asked[:answered] || 0) >= rules.a_run ->
        {:ask,
         gettext("This answer waits because the run already answered {$count} times.",
           count: rules.a_run
         )}

      true ->
        :alone
    end
  end

  defp made_from(%{read_more?: true}),
    do:
      gettext(
        "This answer waits because it was made from something that whoever asked may not read."
      )

  defp made_from(%{other_words?: true}),
    do:
      gettext(
        "This answer waits because it was made from other words from outside the site, not only from what was asked."
      )

  defp made_from(_asked), do: nil

  defp longest(account) do
    case Accounts.platform(account) do
      {:ok, platform} -> platform.info().text_limit
      _its_plugin_is_gone -> 0
    end
  end

  defp plugged(room, answer, asked) do
    data = %{
      room: room,
      writer: asked[:writer],
      run_id: asked[:run_id],
      text: answer.text,
      decision: nil
    }

    case Hooks.call(Events.channel_reply(), data, room.site_id) do
      %{decision: {way, why}} when way in [:ask, :never] and is_binary(why) -> {way, why}
      %{decision: _nothing_stricter} -> :alone
      _it_failed -> {:ask, gettext("This answer waits because a plugin that checks it failed.")}
    end
  end

  defp stricter(_way, {:never, _why} = never), do: never
  defp stricter(:alone, plugged), do: plugged
  defp stricter(way, _plugged), do: way

  @doc "Whether `text` has a link to anything but a host of the site `site_id`."
  @spec leaves?(String.t(), String.t()) :: boolean()
  def leaves?(text, site_id) do
    for(
      link <- @links,
      written <- [text, shown(text)],
      [found] <- Regex.scan(link, written),
      do: found
    )
    |> Enum.any?(&(not own?(address(&1), site_id)))
  end

  # The words as they are read, without their marks, which could hide a host from who looks for one.
  defp shown(text), do: text |> Marks.read() |> Enum.map_join(&elem(&1, 1))

  defp address("//" <> rest), do: "https://" <> rest

  defp address(link) do
    case String.contains?(link, "://") do
      true -> link
      false -> "https://" <> link
    end
  end

  # A browser reads a backslash as a slash and a name before "@" as nobody, so neither is ever the site's.
  defp own?(address, site_id) do
    String.starts_with?(String.downcase(address), ["https://", "http://"]) and
      not String.contains?(address, ["\\", "@"]) and Origin.own_address?(address, site_id)
  end

  @doc """
  How the step `step` of `run` answers the chat that started it, before the level gate is asked: nil when
  it is no such answer, and the gate decides. `at` holds what the engine knows of the step: its `level`,
  its `facts` (`MishkaAutomation.Trust.Gate.of/2`), the run's data it is `given`, the run's `steps`
  by their id, and the marks of words from outside it read that nobody vouched for (`unread`).
  """
  @spec of_step(map(), map(), %{
          :level => 1..4,
          :facts => map(),
          :given => map(),
          :steps => %{String.t() => map()},
          optional(:unread) => [Words.mark()],
          optional(atom()) => term()
        }) :: way() | nil
  def of_step(%{started_by_kind: :chat} = run, %{"type" => @send} = step, at) do
    with %{effect: :outside, publishes: false, risk_class: nil} <- at.facts,
         text when is_binary(text) <- SendMessage.answer(step["settings"], at.given),
         %{} = room <- Room.fetch(run.site_id, Room.here(), at.given) do
      way = way(room, %{text: text}, asked(run, at))
      at_level(at.level, way)
    else
      _another_message -> nil
    end
  end

  def of_step(_run, _step, _at), do: nil

  defp at_level(_level, {:never, _why} = never), do: never

  defp at_level(1, _way),
    do: {:ask, gettext("This answer waits because the workflow is at level 1.")}

  defp at_level(_level, way), do: way

  # One read of what the run did, which holds each step of its branches too.
  defp asked(run, at) do
    done =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and state == :succeeded)
      |> Ash.Query.select([:type, :step_id, :tool, :level_gate])
      |> Ash.read!(tenant: run.site_id, authorize?: false)

    asker = Asker.of(run)

    %{
      run_id: run.id,
      answered: Enum.count(done, &(&1.type == @send and &1.level_gate == :alone)),
      read_more?: Asker.read_more?(asker, {done, at.steps, run.site_id}),
      other_words?: (at[:unread] || []) -- input_marks(run) != [],
      writer: %{
        name: run.input["from"],
        external_id: run.input["from_id"],
        person: if(asker != :guest, do: asker.id)
      }
    }
  end

  defp input_marks(%{data: %{"touched" => %{"input" => marks}}}), do: marks
  defp input_marks(_run), do: []
end
